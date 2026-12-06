// SPDX-License-Identifier: MIT -- local window and portal-authorized screen frames.
#include "../../sdk/include/mine/screen_capture_abi.h"
#include "decode_metal.hpp"
#include "decode_devices.hpp"
#include "screen_window.hpp"
#include <drm_fourcc.h>
#include <linux/dma-buf.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <poll.h>
#include <sys/stat.h>
#include <gio/gio.h>
#include <gio/gunixfdlist.h>
#include <pipewire/pipewire.h>
#include <spa/param/video/format-utils.h>
#include <spa/param/buffers.h>
#include <spa/buffer/meta.h>
extern "C" {
#include <libswscale/swscale.h>
}
#include <algorithm>
#include <atomic>
#include <chrono>
#include <climits>
#include <cmath>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>
#include <unistd.h>

namespace mine {
namespace {
constexpr char service[]="org.freedesktop.portal.Desktop",path[]="/org/freedesktop/portal/desktop";
constexpr char screenInterface[]="org.freedesktop.portal.ScreenCast";
constexpr uint32_t bgra=0x42475241,nv12=0x34323076;
struct Variant { GVariant *p=nullptr;~Variant(){if(p)g_variant_unref(p);} };
struct Error { GError *p=nullptr;~Error(){if(p)g_error_free(p);} };
struct Bus {GDBusConnection *p=nullptr;~Bus(){if(p)g_object_unref(p);} };
struct ScreenBufferLease;
struct Snapshot {
    std::mutex cpuMutex;
    std::shared_ptr<ScreenBufferLease> dma;
    mine_gfx_video_dma_buf descriptor{};
    std::vector<uint8_t> pixels;
    std::shared_ptr<const WindowCaptureFrame> windowFrame;
    uint32_t width=0,height=0,flags=0;
    int64_t pts=0,duration=0;
    const uint8_t *data() const {
        return windowFrame ? reinterpret_cast<const uint8_t *>(windowFrame->pixels.data()) : pixels.data();
    }
    size_t bytes() const {
        return windowFrame ? windowFrame->pixels.size() * sizeof(uint32_t) : pixels.size();
    }
};
#include "screen_dmabuf.inc"
struct Capture;
struct Frame { std::shared_ptr<Snapshot> image;std::weak_ptr<Capture> origin;mine_screen_request request{}; };
struct Capture : std::enable_shared_from_this<Capture> {
    std::shared_ptr<ScreenConnection> connection;
    uint32_t sourceNode=PW_ID_ANY,sourceDevice=PW_ID_ANY,sourceRenderMajor=0,sourceRenderMinor=0;
    std::unordered_map<uint32_t,std::string> busPaths;
    std::mutex mutex;
    std::condition_variable condition;
    std::shared_ptr<WindowCaptureSource> localWindow;
    std::atomic<bool> cancelled=false;
    GCancellable *cancellable=g_cancellable_new();
    GMainContext *context=nullptr;
    GDBusConnection *bus=nullptr;
    std::string session,message;
    std::thread thread;
    int error=0;
    bool starting=false,ready=false;
    mine_screen_request request{};
    mine_screen_stats stats{};
    std::deque<std::shared_ptr<Snapshot>> queue;
    int64_t lastPTS=INT64_MIN;
    pw_thread_loop *loop=nullptr;
    pw_context *pwContext=nullptr;
    pw_core *core=nullptr;
    pw_stream *stream=nullptr;
    spa_hook streamListener{},coreListener{};
    spa_video_info_raw video{};
    ~Capture(){if(thread.joinable()){if(thread.get_id()==std::this_thread::get_id())thread.detach();else thread.join();}g_object_unref(cancellable);}
    void wake(){GMainContext *target=nullptr;{std::lock_guard lock(mutex);if(context)target=g_main_context_ref(context);}if(target){g_main_context_wakeup(target);g_main_context_unref(target);}condition.notify_all();}
    void fail(int status,const std::string &text){ {std::lock_guard lock(mutex);if(!error){error=status;message=text;}}wake(); }
    int status(){std::lock_guard lock(mutex);return error;}
};
std::mutex registryMutex;
std::atomic<uint64_t> nextToken=1;
std::unordered_map<uint64_t,std::shared_ptr<Capture>> captures;
std::unordered_map<uint64_t,std::shared_ptr<Frame>> frames;
std::shared_ptr<Capture> capture(void *token){std::lock_guard lock(registryMutex);auto i=captures.find(reinterpret_cast<uintptr_t>(token));return i==captures.end()?nullptr:i->second;}
std::shared_ptr<Frame> frame(uint64_t token){std::lock_guard lock(registryMutex);auto i=frames.find(token);return i==frames.end()?nullptr:i->second;}
int64_t now(){return std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();}
std::string errorText(Error &error,const char *fallback){return error.p?error.p->message:fallback;}
int portalStatus(Error &error,bool cancelled=false) {
    if(cancelled || (error.p && g_error_matches(error.p,G_IO_ERROR,G_IO_ERROR_CANCELLED)))return MINE_SCREEN_CANCELLED;
    gchar *remote=error.p?g_dbus_error_get_remote_error(error.p):nullptr;std::string name=remote?remote:"";g_free(remote);
    if(name=="org.freedesktop.portal.Error.NotAllowed" || name=="org.freedesktop.DBus.Error.AccessDenied")return MINE_CAPTURE_PERMISSION;
    if(name=="org.freedesktop.DBus.Error.ServiceUnknown" || name=="org.freedesktop.DBus.Error.NameHasNoOwner" || name=="org.freedesktop.DBus.Error.UnknownMethod" || name=="org.freedesktop.DBus.Error.UnknownInterface")return MINE_CAPTURE_UNSUPPORTED;
    return MINE_CAPTURE_IO;
}
GDBusConnection *connectBus(GCancellable *cancel,Error &error) {
    gchar *address=g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION,cancel,&error.p);if(!address)return nullptr;
    auto flags=static_cast<GDBusConnectionFlags>(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT|G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION);
    auto *bus=g_dbus_connection_new_for_address_sync(address,flags,nullptr,cancel,&error.p);g_free(address);return bus;
}
int available(uint32_t *cursorModes) {
    if(cursorModes)*cursorModes=0;
    Error error;Bus bus{connectBus(nullptr,error)};if(!bus.p)return MINE_CAPTURE_UNSUPPORTED;
    Variant reply{g_dbus_connection_call_sync(bus.p,service,path,"org.freedesktop.DBus.Properties","GetAll",g_variant_new("(s)",screenInterface),G_VARIANT_TYPE("(a{sv})"),G_DBUS_CALL_FLAGS_NONE,3000,nullptr,&error.p)};
    if(!reply.p)return MINE_CAPTURE_UNSUPPORTED;
    Variant values;g_variant_get(reply.p,"(@a{sv})",&values.p);guint sources=0,cursors=1;
    if(!g_variant_lookup(values.p,"AvailableSourceTypes","u",&sources) || !(sources&1))return MINE_CAPTURE_UNSUPPORTED;
    g_variant_lookup(values.p,"AvailableCursorModes","u",&cursors);if(cursorModes)*cursorModes=cursors;
    return MINE_CAPTURE_OK;
}
struct Response {
    bool done=false;guint code=2;GVariant *values=nullptr;
    ~Response(){if(values)g_variant_unref(values);}
};
std::string token(const char *kind){return std::string("mine_")+kind+"_"+std::to_string(getpid())+"_"+std::to_string(nextToken.fetch_add(1));}
GVariant *options(const std::string &handle) {
    GVariantBuilder b;g_variant_builder_init(&b,G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&b,"{sv}","handle_token",g_variant_new_string(handle.c_str()));return g_variant_builder_end(&b);
}
int request(Capture &owner,const char *method,GVariant *parameters,const std::string &handle,GVariant **values) {
    auto sender=std::string(g_dbus_connection_get_unique_name(owner.bus));sender.erase(0,1);std::replace(sender.begin(),sender.end(),'.','_');
    auto expected="/org/freedesktop/portal/desktop/request/"+sender+"/"+handle;
    auto *response=new Response;
    guint signal=g_dbus_connection_signal_subscribe(owner.bus,service,"org.freedesktop.portal.Request","Response",expected.c_str(),nullptr,G_DBUS_SIGNAL_FLAGS_NONE,
        [](GDBusConnection *,const gchar *,const gchar *,const gchar *,const gchar *,GVariant *p,gpointer opaque){auto *r=static_cast<Response *>(opaque);g_variant_get(p,"(u@a{sv})",&r->code,&r->values);r->done=true;},response,[](gpointer p){delete static_cast<Response *>(p);});
    Error error;Variant reply{g_dbus_connection_call_sync(owner.bus,service,path,screenInterface,method,parameters,G_VARIANT_TYPE("(o)"),G_DBUS_CALL_FLAGS_NONE,10000,owner.cancellable,&error.p)};
    int status=0;
    if(!reply.p){status=portalStatus(error,owner.cancelled);owner.fail(status,errorText(error,"Portal request failed"));}
    else {
        const gchar *actual=nullptr;g_variant_get(reply.p,"(&o)",&actual);
        if(expected!=actual){status=MINE_CAPTURE_IO;owner.fail(status,"Portal returned a different request handle");}
        else {
            while(!response->done && !owner.cancelled && !owner.status())g_main_context_iteration(owner.context,TRUE);
            if(owner.cancelled)status=MINE_SCREEN_CANCELLED;
            else if(owner.status())status=owner.status();
            else if(response->code)status=response->code==1?MINE_SCREEN_CANCELLED:MINE_CAPTURE_IO;
            else if(values)*values=g_variant_ref(response->values);
        }
    }
    bool pending=!response->done;g_dbus_connection_signal_unsubscribe(owner.bus,signal);
    if(pending){Error ignored;Variant close{g_dbus_connection_call_sync(owner.bus,service,expected.c_str(),"org.freedesktop.portal.Request","Close",g_variant_new("()"),G_VARIANT_TYPE("()"),G_DBUS_CALL_FLAGS_NONE,2000,nullptr,&ignored.p)};}
    return status;
}
void stateChanged(void *data,pw_stream_state,pw_stream_state state,const char *error) {
    auto &owner=*static_cast<Capture *>(data);
    bool ready;{std::lock_guard lock(owner.mutex);ready=owner.ready;}
    if(!owner.cancelled && state==PW_STREAM_STATE_ERROR)owner.fail(MINE_CAPTURE_IO,error?error:"PipeWire capture error");
    else if(!owner.cancelled && state==PW_STREAM_STATE_UNCONNECTED && ready)owner.fail(MINE_CAPTURE_DISCONNECTED,"PipeWire stream disconnected");
}
void formatChanged(void *data,uint32_t id,const spa_pod *parameter) {
    auto &owner=*static_cast<Capture *>(data);if(id!=SPA_PARAM_Format || !parameter)return;
    spa_video_info_raw info{};
    if(spa_format_video_raw_parse(parameter,&info)<0 || !info.size.width || !info.size.height || info.size.width>16384 || info.size.height>16384 ||
       (info.format!=SPA_VIDEO_FORMAT_BGRA && info.format!=SPA_VIDEO_FORMAT_BGRx && info.format!=SPA_VIDEO_FORMAT_RGBA && info.format!=SPA_VIDEO_FORMAT_RGBx) ||
       (info.transfer_function!=SPA_VIDEO_TRANSFER_UNKNOWN && info.transfer_function!=SPA_VIDEO_TRANSFER_SRGB) ||
       (info.color_primaries!=SPA_VIDEO_COLOR_PRIMARIES_UNKNOWN && info.color_primaries!=SPA_VIDEO_COLOR_PRIMARIES_BT709)) {
        owner.fail(MINE_CAPTURE_UNSUPPORTED,"PipeWire source did not negotiate supported SDR RGB pixels");return;
    }
    owner.video=info;
    uint8_t storage[1024];spa_pod_builder b=SPA_POD_BUILDER_INIT(storage,sizeof(storage));const spa_pod *parameters[4];
    parameters[0]=static_cast<spa_pod *>(spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_ParamBuffers,SPA_PARAM_Buffers,
        SPA_PARAM_BUFFERS_buffers,SPA_POD_CHOICE_RANGE_Int(8,2,16),SPA_PARAM_BUFFERS_blocks,SPA_POD_Int(1),
        SPA_PARAM_BUFFERS_size,SPA_POD_Int(info.size.width*info.size.height*4),SPA_PARAM_BUFFERS_stride,SPA_POD_Int(info.size.width*4),
        SPA_PARAM_BUFFERS_dataType,SPA_POD_CHOICE_FLAGS_Int(info.flags&SPA_VIDEO_FLAG_MODIFIER?(1<<SPA_DATA_DmaBuf):((1<<SPA_DATA_MemPtr)|(1<<SPA_DATA_MemFd)))));
    parameters[1]=static_cast<spa_pod *>(spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_ParamMeta,SPA_PARAM_Meta,SPA_PARAM_META_type,SPA_POD_Id(SPA_META_Header),SPA_PARAM_META_size,SPA_POD_Int(sizeof(spa_meta_header))));
    parameters[2]=static_cast<spa_pod *>(spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_ParamMeta,SPA_PARAM_Meta,SPA_PARAM_META_type,SPA_POD_Id(SPA_META_VideoCrop),SPA_PARAM_META_size,SPA_POD_Int(sizeof(spa_meta_region))));
    parameters[3]=static_cast<spa_pod *>(spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_ParamMeta,SPA_PARAM_Meta,SPA_PARAM_META_type,SPA_POD_Id(SPA_META_VideoTransform),SPA_PARAM_META_size,SPA_POD_Int(sizeof(spa_meta_videotransform))));
    if(pw_stream_update_params(owner.stream,parameters,4)<0)owner.fail(MINE_CAPTURE_IO,"PipeWire buffer negotiation failed");
}
#include "screen_dmabuf_process.inc"
void process(void *data) {
    auto &owner=*static_cast<Capture *>(data);pw_buffer *buffer;
    while((buffer=pw_stream_dequeue_buffer(owner.stream))) {
        auto *b=buffer->buffer;
        try {
            if(owner.cancelled || owner.status() || !owner.video.size.width){pw_stream_queue_buffer(owner.stream,buffer);continue;}
            auto *header=static_cast<spa_meta_header *>(spa_buffer_find_meta_data(b,SPA_META_Header,sizeof(spa_meta_header)));
            if(header && (header->flags&(SPA_META_HEADER_FLAG_CORRUPTED|SPA_META_HEADER_FLAG_GAP))){std::lock_guard lock(owner.mutex);++owner.stats.dropped;pw_stream_queue_buffer(owner.stream,buffer);continue;}
            auto *transform=static_cast<spa_meta_videotransform *>(spa_buffer_find_meta_data(b,SPA_META_VideoTransform,sizeof(spa_meta_videotransform)));
            if(transform && transform->transform!=SPA_META_TRANSFORMATION_None){owner.fail(MINE_CAPTURE_UNSUPPORTED,"Transformed PipeWire screen buffers require a transformation provider");pw_stream_queue_buffer(owner.stream,buffer);continue;}
            if(b->n_datas==1&&b->datas[0].type==SPA_DATA_DmaBuf){
                if(!processDmaBuf(owner,buffer,header))pw_stream_queue_buffer(owner.stream,buffer);
                continue;
            }
            if(b->n_datas!=1 || !b->datas[0].data || !b->datas[0].chunk ||
               (b->datas[0].type!=SPA_DATA_MemPtr && b->datas[0].type!=SPA_DATA_MemFd)){owner.fail(MINE_CAPTURE_UNSUPPORTED,"The screen stream requires mapped RGB memory");pw_stream_queue_buffer(owner.stream,buffer);continue;}
            auto &pixels=b->datas[0];auto &chunk=*pixels.chunk;uint32_t w=owner.video.size.width,h=owner.video.size.height,x=0,y=0;
            auto *crop=static_cast<spa_meta_region *>(spa_buffer_find_meta_data(b,SPA_META_VideoCrop,sizeof(spa_meta_region)));
            if(crop && spa_meta_region_is_valid(crop)) {
                if(crop->region.position.x<0 || crop->region.position.y<0 || uint64_t(crop->region.position.x)+crop->region.size.width>w || uint64_t(crop->region.position.y)+crop->region.size.height>h){owner.fail(MINE_CAPTURE_INVALID,"Invalid PipeWire visible crop");pw_stream_queue_buffer(owner.stream,buffer);continue;}
                x=crop->region.position.x;y=crop->region.position.y;w=crop->region.size.width;h=crop->region.size.height;
            }
            int64_t stride=chunk.stride,first=int64_t(chunk.offset)+int64_t(y)*stride+int64_t(x)*4,last=first+int64_t(h-1)*stride;
            if(!stride || chunk.offset>pixels.maxsize || chunk.size>pixels.maxsize-chunk.offset || std::min(first,last)<chunk.offset ||
               uint64_t(std::max(first,last))+uint64_t(w)*4>uint64_t(chunk.offset)+chunk.size) {owner.fail(MINE_CAPTURE_INVALID,"Invalid PipeWire pixel span");pw_stream_queue_buffer(owner.stream,buffer);continue;}
            int64_t pts=header && header->pts>=0?header->pts:now();
            { std::lock_guard lock(owner.mutex);
                int64_t minimum=owner.request.max_rate_numerator?int64_t(uint64_t(owner.request.max_rate_denominator)*1000000000/owner.request.max_rate_numerator):0;
                if(owner.lastPTS!=INT64_MIN && pts<owner.lastPTS+minimum && !(header && header->flags&SPA_META_HEADER_FLAG_DISCONT)) {++owner.stats.dropped;pw_stream_queue_buffer(owner.stream,buffer);continue;}
            }
            auto image=std::make_shared<Snapshot>();image->width=w;image->height=h;image->pts=pts;image->flags=header?header->flags:0;
            if(owner.video.framerate.num)image->duration=int64_t(uint64_t(owner.video.framerate.denom)*1000000000/owner.video.framerate.num);
            image->pixels.resize(size_t(w)*h*4);
            for(uint32_t row=0;row<h;++row) {
                auto *source=static_cast<const uint8_t *>(pixels.data)+first+int64_t(row)*stride;auto *target=image->pixels.data()+size_t(row)*w*4;
                if(owner.video.format==SPA_VIDEO_FORMAT_BGRA)std::memcpy(target,source,size_t(w)*4);
                else for(uint32_t column=0;column<w;++column) {
                    bool rgb=owner.video.format==SPA_VIDEO_FORMAT_RGBA || owner.video.format==SPA_VIDEO_FORMAT_RGBx;
                    target[column*4]=source[column*4+(rgb?2:0)];target[column*4+1]=source[column*4+1];target[column*4+2]=source[column*4+(rgb?0:2)];
                    target[column*4+3]=owner.video.format==SPA_VIDEO_FORMAT_RGBA?source[column*4+3]:255;
                }
            }
            {std::lock_guard lock(owner.mutex);
                ++owner.stats.received;owner.stats.cpu_snapshot_bytes+=image->pixels.size();owner.lastPTS=pts;
                if(owner.request.discards_late){owner.stats.dropped+=owner.queue.size();owner.queue.clear();}
                if(owner.queue.size()>=64){owner.error=MINE_CAPTURE_IO;owner.message="The screen consumer did not drain its lossless frame queue";}
                else {owner.queue.push_back(image);owner.ready=true;}
            }
            owner.wake();
        } catch(const std::bad_alloc &) {owner.fail(MINE_CAPTURE_MEMORY,"Cannot allocate the screen frame");}
        pw_stream_queue_buffer(owner.stream,buffer);
    }
}
void sourceProperties(ScreenConnection *c,uint32_t id,const spa_dict *properties) {
    auto owner=c->owner.lock();if(!owner||!properties)return;
    if(const auto*bus=spa_dict_lookup_item(properties,PW_KEY_DEVICE_BUS_PATH)){
        if(bus->value)owner->busPaths[id]=bus->value;else owner->busPaths.erase(id);
    }
    if(id==owner->sourceNode)if(const auto*device=spa_dict_lookup_item(properties,PW_KEY_DEVICE_ID)){
        uint32_t number;owner->sourceDevice=device->value&&decode_devices::number(device->value,number)?number:PW_ID_ANY;
    }
    owner->sourceRenderMajor=owner->sourceRenderMinor=0;
    auto found=owner->busPaths.find(owner->sourceNode);if(found==owner->busPaths.end())found=owner->busPaths.find(owner->sourceDevice);
    if(found!=owner->busPaths.end())for(auto &device:decode_devices::enumerate()){
        if(found->second=="pci-"+std::filesystem::path(device.physical).filename().string()||found->second==device.physical){owner->sourceRenderMajor=device.device_major;owner->sourceRenderMinor=device.device_minor;break;}
    }
    if(owner->sourceDevice!=PW_ID_ANY&&!c->device){
        c->device=static_cast<pw_device*>(pw_registry_bind(c->registry,owner->sourceDevice,PW_TYPE_INTERFACE_Device,PW_VERSION_DEVICE,0));
        if(c->device){static const pw_device_events events={.version=PW_VERSION_DEVICE_EVENTS,.info=[](void*p,const pw_device_info*info){auto*c=static_cast<ScreenConnection*>(p);if(auto o=c->owner.lock())sourceProperties(c,o->sourceDevice,info->props);}};pw_device_add_listener(c->device,&c->deviceListener,&events,c);}
    }
}
const pw_stream_events streamEvents={.version=PW_VERSION_STREAM_EVENTS,
 .state_changed=[](void*p,pw_stream_state before,pw_stream_state after,const char*message){if(auto owner=static_cast<ScreenConnection*>(p)->owner.lock())stateChanged(owner.get(),before,after,message);},
 .param_changed=[](void*p,uint32_t id,const spa_pod*pod){if(auto owner=static_cast<ScreenConnection*>(p)->owner.lock())formatChanged(owner.get(),id,pod);},
 .remove_buffer=[](void*p,pw_buffer*buffer){auto*c=static_cast<ScreenConnection*>(p);if(auto it=c->buffers.find(buffer);it!=c->buffers.end()){if(auto lease=it->second.lock())lease->buffer=nullptr;c->buffers.erase(it);}},
 .process=[](void*p){if(auto owner=static_cast<ScreenConnection*>(p)->owner.lock())process(owner.get());}};
const pw_core_events coreEvents={.version=PW_VERSION_CORE_EVENTS,.error=[](void *data,uint32_t id,int,int code,const char *message){if(id==PW_ID_CORE && code<0){auto &owner=*static_cast<Capture *>(data);if(!owner.cancelled)owner.fail(MINE_CAPTURE_DISCONNECTED,message?message:"PipeWire remote disconnected");}}};
int connectPipeWire(Capture &owner,int fd,uint32_t node) {
    static std::once_flag initialized;std::call_once(initialized,[]{pw_init(nullptr,nullptr);});
    owner.connection=std::shared_ptr<ScreenConnection>(new ScreenConnection,[](ScreenConnection*p){
        if(p->running&&pw_thread_loop_in_thread(p->loop))std::thread([p]{delete p;}).detach();else delete p;
    });auto c=owner.connection;c->owner=owner.shared_from_this();owner.sourceNode=node;
    owner.loop=c->loop=pw_thread_loop_new("mine-screen-capture",nullptr);if(!owner.loop){close(fd);return MINE_CAPTURE_MEMORY;}
    owner.pwContext=c->context=pw_context_new(pw_thread_loop_get_loop(owner.loop),nullptr,0);if(!owner.pwContext){close(fd);return MINE_CAPTURE_MEMORY;}
    owner.core=c->core=pw_context_connect_fd(owner.pwContext,fd,nullptr,0);if(!owner.core)return MINE_CAPTURE_IO;
    pw_core_add_listener(owner.core,&owner.coreListener,&coreEvents,&owner);
    owner.stream=c->stream=pw_stream_new(owner.core,"Mine authorized screen capture",pw_properties_new(PW_KEY_MEDIA_TYPE,"Video",PW_KEY_MEDIA_CATEGORY,"Capture",PW_KEY_MEDIA_ROLE,"Screen",nullptr));
    if(!owner.stream)return MINE_CAPTURE_MEMORY;
    c->loop=owner.loop;c->context=owner.pwContext;c->core=owner.core;c->stream=owner.stream;
    pw_stream_add_listener(owner.stream,&c->streamListener,&streamEvents,c.get());
    c->registry=pw_core_get_registry(owner.core,PW_VERSION_REGISTRY,0);
    static const pw_registry_events registryEvents={.version=PW_VERSION_REGISTRY_EVENTS,.global=[](void*p,uint32_t id,uint32_t,const char*type,uint32_t,const spa_dict*properties){
        auto*c=static_cast<ScreenConnection*>(p);auto owner=c->owner.lock();if(!owner)return;
        sourceProperties(c,id,properties);
        if(id==owner->sourceNode&&!c->node&&std::strcmp(type,PW_TYPE_INTERFACE_Node)==0){
            c->node=static_cast<pw_node*>(pw_registry_bind(c->registry,id,PW_TYPE_INTERFACE_Node,PW_VERSION_NODE,0));
            if(c->node){static const pw_node_events events={.version=PW_VERSION_NODE_EVENTS,.info=[](void*p,const pw_node_info*info){auto*c=static_cast<ScreenConnection*>(p);if(auto o=c->owner.lock())sourceProperties(c,o->sourceNode,info->props);}};pw_node_add_listener(c->node,&c->nodeListener,&events,c);}
        }
    },.global_remove=[](void*p,uint32_t id){auto*c=static_cast<ScreenConnection*>(p);if(auto owner=c->owner.lock()){
        owner->busPaths.erase(id);if(id==owner->sourceNode||id==owner->sourceDevice)owner->sourceRenderMajor=owner->sourceRenderMinor=0;
    }}};
    pw_registry_add_listener(c->registry,&c->registryListener,&registryEvents,c.get());
    uint8_t storage[2048];spa_pod_builder b=SPA_POD_BUILDER_INIT(storage,sizeof(storage));
    spa_rectangle preferred={owner.request.preferred_pixel_width,owner.request.preferred_pixel_height},minimum={1,1},maximum={16384,16384};
    spa_fraction rate={owner.request.max_rate_numerator?owner.request.max_rate_numerator:30,owner.request.max_rate_denominator?owner.request.max_rate_denominator:1},zero={0,1};
    const spa_pod *dma=static_cast<spa_pod *>(spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_Format,SPA_PARAM_EnumFormat,
        SPA_FORMAT_mediaType,SPA_POD_Id(SPA_MEDIA_TYPE_video),SPA_FORMAT_mediaSubtype,SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
        SPA_FORMAT_VIDEO_format,SPA_POD_Id(SPA_VIDEO_FORMAT_BGRA),SPA_FORMAT_VIDEO_modifier,SPA_POD_Long(DRM_FORMAT_MOD_LINEAR),
        SPA_FORMAT_VIDEO_size,SPA_POD_CHOICE_RANGE_Rectangle(&preferred,&minimum,&maximum),SPA_FORMAT_VIDEO_framerate,SPA_POD_CHOICE_RANGE_Fraction(&rate,&zero,&rate)));
    const spa_pod *parameters[]={dma,static_cast<spa_pod *>(spa_pod_builder_add_object(&b,SPA_TYPE_OBJECT_Format,SPA_PARAM_EnumFormat,
        SPA_FORMAT_mediaType,SPA_POD_Id(SPA_MEDIA_TYPE_video),SPA_FORMAT_mediaSubtype,SPA_POD_Id(SPA_MEDIA_SUBTYPE_raw),
        SPA_FORMAT_VIDEO_format,SPA_POD_CHOICE_ENUM_Id(4,SPA_VIDEO_FORMAT_BGRA,SPA_VIDEO_FORMAT_BGRx,SPA_VIDEO_FORMAT_RGBA,SPA_VIDEO_FORMAT_RGBx),
        SPA_FORMAT_VIDEO_size,SPA_POD_CHOICE_RANGE_Rectangle(&preferred,&minimum,&maximum),
        SPA_FORMAT_VIDEO_framerate,SPA_POD_CHOICE_RANGE_Fraction(&rate,&zero,&rate)))};
    int result=pw_stream_connect(owner.stream,PW_DIRECTION_INPUT,node,static_cast<pw_stream_flags>(PW_STREAM_FLAG_AUTOCONNECT|PW_STREAM_FLAG_MAP_BUFFERS),parameters,2);
    if(result<0)return MINE_CAPTURE_IO;
    if(pw_thread_loop_start(owner.loop)<0)return MINE_CAPTURE_IO;
    c->running=true;return MINE_CAPTURE_OK;
}
void closePipeWire(Capture &owner) {
    auto c=owner.connection;
    if(c&&c->loop){
        if(c->running)pw_thread_loop_lock(c->loop);
        c->owner.reset();owner.connection.reset();
        if(c->stream)pw_stream_set_active(c->stream,false);
        if(owner.core)spa_hook_remove(&owner.coreListener);
        if(c->running)pw_thread_loop_unlock(c->loop);
    }
    std::deque<std::shared_ptr<Snapshot>> discarded;{std::lock_guard lock(owner.mutex);discarded.swap(owner.queue);}
    owner.stream=nullptr;owner.core=nullptr;owner.pwContext=nullptr;owner.loop=nullptr;
    // A retained sample owns its connection and real dequeued buffer. Closing
    // the capture session does not return a buffer still sampled by the GPU.
}

void runPortal(const std::shared_ptr<Capture> &p) {
    auto &owner=*p;GMainContext *context=g_main_context_new();g_main_context_push_thread_default(context);
    {std::lock_guard lock(owner.mutex);owner.context=context;}
    GSource *tick=g_timeout_source_new(100);g_source_set_callback(tick,[](gpointer)->gboolean{return G_SOURCE_CONTINUE;},nullptr,nullptr);g_source_attach(tick,context);
    Error error;Bus bus{connectBus(owner.cancellable,error)};owner.bus=bus.p;guint closed=0,vanished=0;gulong busClosed=0;
    if(!bus.p)owner.fail(owner.cancelled?MINE_SCREEN_CANCELLED:MINE_CAPTURE_UNSUPPORTED,errorText(error,"No session portal bus"));
    else {
        busClosed=g_signal_connect(bus.p,"closed",G_CALLBACK(+[](GDBusConnection *,gboolean,GError *,gpointer data){auto &o=*static_cast<Capture *>(data);if(!o.cancelled)o.fail(MINE_CAPTURE_DISCONNECTED,"Portal bus disconnected");}),&owner);
        vanished=g_dbus_connection_signal_subscribe(bus.p,"org.freedesktop.DBus","org.freedesktop.DBus","NameOwnerChanged","/org/freedesktop/DBus",service,G_DBUS_SIGNAL_FLAGS_NONE,
            [](GDBusConnection *,const gchar *,const gchar *,const gchar *,const gchar *,GVariant *v,gpointer data){const char *name,*old,*next;g_variant_get(v,"(&s&s&s)",&name,&old,&next);auto &o=*static_cast<Capture *>(data);if(*old && !*next && !o.cancelled)o.fail(MINE_CAPTURE_DISCONNECTED,"Screen portal service disappeared");},&owner,nullptr);
        auto handle=token("create"),sessionToken=token("session");GVariantBuilder create;g_variant_builder_init(&create,G_VARIANT_TYPE_VARDICT);
        g_variant_builder_add(&create,"{sv}","handle_token",g_variant_new_string(handle.c_str()));g_variant_builder_add(&create,"{sv}","session_handle_token",g_variant_new_string(sessionToken.c_str()));
        Variant created;int status=request(owner,"CreateSession",g_variant_new("(@a{sv})",g_variant_builder_end(&create)),handle,&created.p);
        if(!status) {
            const char *session=nullptr;if(!g_variant_lookup(created.p,"session_handle","&o",&session) && !g_variant_lookup(created.p,"session_handle","&s",&session))status=MINE_CAPTURE_IO;
            else owner.session=session;
        }
        if(!status) {
            closed=g_dbus_connection_signal_subscribe(bus.p,service,"org.freedesktop.portal.Session","Closed",owner.session.c_str(),nullptr,G_DBUS_SIGNAL_FLAGS_NONE,
                [](GDBusConnection *,const gchar *,const gchar *,const gchar *,const gchar *,GVariant *,gpointer data){auto &o=*static_cast<Capture *>(data);if(!o.cancelled)o.fail(MINE_CAPTURE_DISCONNECTED,"Screen capture permission was revoked or the portal session closed");},&owner,nullptr);
            handle=token("select");GVariantBuilder select;g_variant_builder_init(&select,G_VARIANT_TYPE_VARDICT);
            g_variant_builder_add(&select,"{sv}","handle_token",g_variant_new_string(handle.c_str()));g_variant_builder_add(&select,"{sv}","types",g_variant_new_uint32(1));
            g_variant_builder_add(&select,"{sv}","multiple",g_variant_new_boolean(FALSE));g_variant_builder_add(&select,"{sv}","cursor_mode",g_variant_new_uint32(owner.request.captures_cursor?2:1));
            status=request(owner,"SelectSources",g_variant_new("(o@a{sv})",owner.session.c_str(),g_variant_builder_end(&select)),handle,nullptr);
        }
        Variant started;
        if(!status) {handle=token("start");status=request(owner,"Start",g_variant_new("(os@a{sv})",owner.session.c_str(),"",options(handle)),handle,&started.p);}
        guint32 node=0;
        if(!status) {
            Variant streams{g_variant_lookup_value(started.p,"streams",G_VARIANT_TYPE("a(ua{sv})"))};
            if(!streams.p || g_variant_n_children(streams.p)!=1)status=MINE_CAPTURE_UNSUPPORTED;
            else {
                Variant first{g_variant_get_child_value(streams.p,0)},properties;g_variant_get(first.p,"(u@a{sv})",&node,&properties.p);
                gint x=0,y=0,w=0,h=0;guint source=1;
                bool position=g_variant_lookup(properties.p,"position","(ii)",&x,&y),size=g_variant_lookup(properties.p,"size","(ii)",&w,&h);
                g_variant_lookup(properties.p,"source_type","u",&source);
                if(source!=1 || !node || node==PW_ID_ANY || ((position&&size) && (x!=owner.request.logical_x || y!=owner.request.logical_y || w!=int(owner.request.logical_width) || h!=int(owner.request.logical_height))) ||
                   ((!position || !size) && owner.request.display_count!=1))status=MINE_CAPTURE_UNSUPPORTED;
            }
        }
        if(!status) {
            GVariantBuilder empty;g_variant_builder_init(&empty,G_VARIANT_TYPE_VARDICT);GUnixFDList *descriptors=nullptr;Error remoteError;
            Variant remote{g_dbus_connection_call_with_unix_fd_list_sync(bus.p,service,path,screenInterface,"OpenPipeWireRemote",g_variant_new("(o@a{sv})",owner.session.c_str(),g_variant_builder_end(&empty)),G_VARIANT_TYPE("(h)"),G_DBUS_CALL_FLAGS_NONE,10000,nullptr,&descriptors,owner.cancellable,&remoteError.p)};
            int fd=-1;if(remote.p && descriptors){gint index=-1;g_variant_get(remote.p,"(h)",&index);fd=g_unix_fd_list_get(descriptors,index,&remoteError.p);}if(descriptors)g_object_unref(descriptors);
            if(fd<0){status=portalStatus(remoteError,owner.cancelled);owner.fail(status,errorText(remoteError,"No authorized PipeWire remote"));}
            else {fcntl(fd,F_SETFD,FD_CLOEXEC);status=connectPipeWire(owner,fd,node);}
        }
        if(status)owner.fail(status,status==MINE_SCREEN_CANCELLED?"Screen capture was cancelled":"The selected screen or capture format is unavailable");
        auto deadline=std::chrono::steady_clock::now()+std::chrono::seconds(10);
        while(!owner.cancelled && !owner.status()) {
            bool ready;{std::lock_guard lock(owner.mutex);ready=owner.ready;}
            if(!ready && std::chrono::steady_clock::now()>deadline){owner.fail(MINE_SCREEN_TIMEOUT,"No screen frame arrived from the authorized PipeWire source");break;}
            g_main_context_iteration(context,TRUE);
        }
    }
    closePipeWire(owner);
    if(bus.p) {
        if(closed)g_dbus_connection_signal_unsubscribe(bus.p,closed);if(vanished)g_dbus_connection_signal_unsubscribe(bus.p,vanished);
        if(!owner.session.empty()){Error ignored;Variant close{g_dbus_connection_call_sync(bus.p,service,owner.session.c_str(),"org.freedesktop.portal.Session","Close",g_variant_new("()"),G_VARIANT_TYPE("()"),G_DBUS_CALL_FLAGS_NONE,2000,nullptr,&ignored.p)};}
        if(busClosed)g_signal_handler_disconnect(bus.p,busClosed);Error ignored;g_dbus_connection_close_sync(bus.p,nullptr,&ignored.p);
    }
    {std::lock_guard lock(owner.mutex);owner.bus=nullptr;owner.context=nullptr;}
    g_source_destroy(tick);g_source_unref(tick);g_main_context_pop_thread_default(context);g_main_context_unref(context);owner.condition.notify_all();
}
int create(void **out) {
    if(!out)return MINE_CAPTURE_INVALID;*out=nullptr;
    try {auto p=std::make_shared<Capture>();uint64_t id=nextToken.fetch_add(1);std::lock_guard lock(registryMutex);captures.emplace(id,p);*out=reinterpret_cast<void *>(id);return MINE_CAPTURE_OK;}catch(const std::bad_alloc &){return MINE_CAPTURE_MEMORY;}
}
void runWindow(Capture &owner, const std::shared_ptr<WindowCaptureSource> &source) {
    const auto &request = owner.request;
    const int64_t interval = request.max_rate_numerator ?
        uint64_t(request.max_rate_denominator) * 1000000000 / request.max_rate_numerator : 0;
    {
        std::lock_guard lock(owner.mutex);
        owner.ready = true;
    }
    owner.condition.notify_all();
    std::shared_ptr<const WindowCaptureFrame> previous;
    auto nextDelivery = std::chrono::steady_clock::time_point::min();
    for (;;) {
        {
            std::unique_lock lock(source->mutex);
            auto finished = [&] { return owner.cancelled || source->closed; };
            source->changed.wait(lock, [&] {
                return finished() || (source->latest && source->latest != previous);
            });
            // Retain the latest update during the interval. It may be the
            // last commit from a window that becomes static.
            if (!finished() && std::chrono::steady_clock::now() < nextDelivery)
                source->changed.wait_until(lock, nextDelivery, finished);
            if (owner.cancelled) return;
            if (source->closed) {
                lock.unlock();
                owner.fail(MINE_CAPTURE_DISCONNECTED, "The captured window was closed or its rendering path changed");
                return;
            }
            previous = source->latest;
        }
        auto image = std::make_shared<Snapshot>();
        image->width = previous->width;
        image->height = previous->height;
        image->pts = previous->pts;
        image->duration = interval;
        image->windowFrame = previous;
        {
            std::lock_guard lock(owner.mutex);
            ++owner.stats.received;
            owner.stats.cpu_snapshot_bytes += image->bytes();
            owner.stats.dropped += owner.queue.size();
            owner.queue.clear();
            owner.queue.push_back(std::move(image));
        }
        nextDelivery = std::chrono::steady_clock::now() + std::chrono::nanoseconds(interval);
        owner.condition.notify_all();
    }
}
int start(void *handle,const mine_screen_request *request) {
    auto p = capture(handle);
    if (!p || !request || (request->struct_size != MINE_SCREEN_REQUEST_BASE_SIZE &&
                          request->struct_size != sizeof(*request))) return MINE_CAPTURE_INVALID;
    mine_screen_request normalized{};
    std::memcpy(&normalized, request, request->struct_size);
    normalized.struct_size = sizeof(normalized);
    request = &normalized;
    if(request->color_matrix > MINE_SCREEN_MATRIX_SMPTE_240M ||
        request->source_kind > MINE_SCREEN_SOURCE_OWN_WINDOW ||
        (request->source_kind == MINE_SCREEN_SOURCE_DISPLAY && !request->display_count) ||
        (request->source_kind == MINE_SCREEN_SOURCE_OWN_WINDOW && !request->window_id) ||
        !request->logical_width || !request->logical_height ||
        !request->preferred_pixel_width || !request->preferred_pixel_height || request->preferred_pixel_width>16384 || request->preferred_pixel_height>16384 ||
        (request->pixel_format!=bgra && request->pixel_format!=nv12) || (request->max_rate_numerator && !request->max_rate_denominator) ||
        !std::isfinite(request->input_scale) || request->input_scale<0 || request->input_scale>8 || request->scaling_mode>1)return MINE_CAPTURE_INVALID;
    {std::lock_guard lock(p->mutex);if(p->starting || p->cancelled)return MINE_CAPTURE_INVALID;p->starting=true;p->request=*request;}
    try {
        std::shared_ptr<WindowCaptureSource> source;
        if (request->source_kind == MINE_SCREEN_SOURCE_OWN_WINDOW) {
            source = wayland_capture_window(request->window_id);
            if (!source) {
                p->fail(MINE_CAPTURE_UNSUPPORTED, "The selected application window has no supported local surface");
                return MINE_CAPTURE_UNSUPPORTED;
            }
            std::lock_guard lock(p->mutex);
            p->localWindow = source;
        }
        p->thread=std::thread([p, source] {
            try {
                if (source) runWindow(*p, source);
                else runPortal(p);
            } catch (const std::bad_alloc &) {
                p->fail(MINE_CAPTURE_MEMORY,"Cannot allocate screen capture state");
                if (!source) closePipeWire(*p);
            } catch (const std::exception &e) {
                p->fail(MINE_CAPTURE_IO,e.what());
                if (!source) closePipeWire(*p);
            }
        });
    } catch (const std::bad_alloc &) { return MINE_CAPTURE_MEMORY; }
      catch (const std::system_error &) { return MINE_CAPTURE_MEMORY; }
    std::unique_lock lock(p->mutex);p->condition.wait(lock,[&]{return p->ready || p->error || p->cancelled;});return p->cancelled?MINE_SCREEN_CANCELLED:p->error;
}
int next(void *handle,uint32_t timeout,mine_screen_frame *out) {
    if(!out)return MINE_CAPTURE_INVALID;*out={};auto p=capture(handle);if(!p || timeout>60000)return MINE_CAPTURE_INVALID;
    try {
        auto delivered=std::make_shared<Frame>();
        {std::unique_lock lock(p->mutex);if(!p->condition.wait_for(lock,std::chrono::milliseconds(timeout),[&]{return p->error || p->cancelled || !p->queue.empty();}))return MINE_SCREEN_TIMEOUT;
            if(p->cancelled)return MINE_SCREEN_CANCELLED;if(p->error)return p->error;
            delivered->image=std::move(p->queue.front());p->queue.pop_front();delivered->request=p->request;delivered->origin=p;++p->stats.delivered;}
        auto &image=*delivered->image;auto &r=delivered->request;uint32_t cw=r.crop_width?r.crop_width:image.width,ch=r.crop_height?r.crop_height:image.height;
        if(uint64_t(r.crop_x)+cw>image.width || uint64_t(r.crop_y_from_bottom)+ch>image.height)return MINE_CAPTURE_INVALID;
        double scale=r.input_scale?r.input_scale:1;
        out->width=r.output_width?r.output_width:std::llround(cw*scale);out->height=r.output_height?r.output_height:std::llround(ch*scale);if(!out->width || !out->height || out->width>16384 || out->height>16384)return MINE_CAPTURE_INVALID;
        out->pts_nanoseconds=image.pts;out->duration_nanoseconds=image.duration;out->source_width=image.width;out->source_height=image.height;
        out->pixel_format=r.pixel_format;out->memory_type=MINE_SCREEN_MEMORY_CPU;out->plane_count=1;out->flags=image.flags;
        out->source_pixel_format=bgra;
        // A window snapshot can be shared by several streams. Keep its mapping
        // native and copy by token so each guest sees independent CV storage.
        out->planes[0]={image.windowFrame ? nullptr : image.data(),image.bytes(),0,UINT64_MAX,-1,image.width*4};out->acquire_fence_fd=out->drm_render_fd=-1;
        if(image.dma){out->memory_type=MINE_SCREEN_MEMORY_DMABUF;out->planes[0]={nullptr,image.dma->size,image.descriptor.offsets[0],image.descriptor.modifier,image.dma->fd,image.descriptor.strides[0]};out->acquire_fence_fd=image.dma->fence;}
        out->token=nextToken.fetch_add(1);std::lock_guard lock(registryMutex);frames.emplace(out->token,delivered);return MINE_CAPTURE_OK;
    }catch(const std::bad_alloc &){return MINE_CAPTURE_MEMORY;}
}
int copy(uint64_t token,const mine_screen_destination planes[3]) {
    auto p=frame(token);if(!p || !planes)return MINE_CAPTURE_INVALID;auto &r=p->request;auto &image=*p->image;
    std::lock_guard pixelsLock(image.cpuMutex);if(image.dma&&image.pixels.empty()){
        if(!readDmaBufCPU(image))return MINE_CAPTURE_UNSUPPORTED;
        if(auto owner=p->origin.lock()){std::lock_guard lock(owner->mutex);owner->stats.cpu_snapshot_bytes+=image.pixels.size();}
    }
    double factor=r.input_scale?r.input_scale:1;
    uint32_t cw=r.crop_width?r.crop_width:image.width,ch=r.crop_height?r.crop_height:image.height,w=r.output_width?r.output_width:std::llround(cw*factor),h=r.output_height?r.output_height:std::llround(ch*factor);
    uint32_t left=r.crop_x,top=image.height-r.crop_y_from_bottom-ch;
    if(r.scaling_mode==1) {
        if(uint64_t(cw)*h>uint64_t(ch)*w){uint32_t trimmed=std::max(1u,uint32_t(uint64_t(ch)*w/h));left+=(cw-trimmed)/2;cw=trimmed;}
        else {uint32_t trimmed=std::max(1u,uint32_t(uint64_t(cw)*h/w));top+=(ch-trimmed)/2;ch=trimmed;}
    }
    unsigned count=r.pixel_format==bgra?1:2;
    uint8_t *destination[4]={};int strides[4]={};
    for(unsigned i=0;i<count;++i){uint64_t row=r.pixel_format==bgra?uint64_t(w)*4:(uint64_t(w)+1)&~uint64_t(1),rows=i?(h+1)/2:h;
        if(!planes[i].data || planes[i].stride<row || planes[i].stride>INT_MAX || rows && (planes[i].stride>UINT64_MAX/rows || planes[i].capacity<planes[i].stride*(rows-1)+row))return MINE_CAPTURE_INVALID;
        destination[i]=static_cast<uint8_t *>(planes[i].data);strides[i]=planes[i].stride;}
    const uint8_t *source[4]={image.data()+(uint64_t(top)*image.width+left)*4,nullptr,nullptr,nullptr};int sourceStrides[4]={int(image.width*4),0,0,0};
    int result;
    if (r.pixel_format == bgra && cw == w && ch == h) {
        for (uint32_t y = 0; y < h; ++y)
            std::memcpy(destination[0] + size_t(y) * strides[0],
                        source[0] + size_t(y) * sourceStrides[0], size_t(w) * 4);
        result = h;
    } else {
        SwsContext *scale=sws_getContext(cw,ch,AV_PIX_FMT_BGRA,w,h,r.pixel_format==bgra?AV_PIX_FMT_BGRA:AV_PIX_FMT_NV12,SWS_BILINEAR,nullptr,nullptr,nullptr);if(!scale)return MINE_CAPTURE_MEMORY;
        static constexpr int matrices[] = {SWS_CS_ITU709, SWS_CS_ITU601, SWS_CS_SMPTE240M};
        const int *matrix = sws_getCoefficients(matrices[r.color_matrix]);
        sws_setColorspaceDetails(scale,matrix,1,matrix,r.pixel_format==bgra?1:0,0,1<<16,1<<16);
        result=sws_scale(scale,source,sourceStrides,0,ch,destination,strides);sws_freeContext(scale);
    }
    if(result==int(h)){if(auto owner=p->origin.lock()){std::lock_guard lock(owner->mutex);owner->stats.cpu_output_bytes+=r.pixel_format==bgra?uint64_t(w)*h*4:uint64_t(w)*h+uint64_t((w+1)/2)*((h+1)/2)*2;}return MINE_CAPTURE_OK;}
    return MINE_CAPTURE_IO;
}
int frameImage(uint64_t token,mine_decode_image*out){
    if(out)*out={};
    try {
    auto f=frame(token);if(!f||!out||!f->image->dma)return MINE_CAPTURE_UNSUPPORTED;
    auto image=f->image;auto&r=f->request;
    if(r.pixel_format!=bgra||r.crop_x||r.crop_y_from_bottom||(r.crop_width&&r.crop_width!=image->width)||(r.crop_height&&r.crop_height!=image->height)||
       (r.output_width&&r.output_width!=image->width)||(r.output_height&&r.output_height!=image->height)||(r.input_scale&&r.input_scale!=1)||
       !image->descriptor.render_major)return MINE_CAPTURE_UNSUPPORTED;
    auto external=std::make_shared<ExternalVideoFrame>();external->image.width=image->width;external->image.height=image->height;external->image.pixel_format=bgra;external->image.strides[0]=image->width*4;external->image.pts=image->pts;
    external->planeCount=1;external->planes[0]=image->descriptor;external->owner=image;
    external->mapCPU=[image,origin=f->origin](mine_decode_image*out,bool)->int{
        std::lock_guard lock(image->cpuMutex);bool empty=image->pixels.empty();if(!readDmaBufCPU(*image))return MINE_DECODE_UNAVAILABLE;
        if(empty)if(auto owner=origin.lock()){std::lock_guard lock(owner->mutex);owner->stats.cpu_snapshot_bytes+=image->pixels.size();}
        out->width=image->width;out->height=image->height;out->pixel_format=bgra;out->planes[0]=image->pixels.data();out->strides[0]=image->width*4;return 0;
    };
    int result=decode_external_image(std::move(external),out);if(!result)++dmaHandoffs;return result;
    }catch(const std::bad_alloc&){return MINE_CAPTURE_MEMORY;}
}
void gpuStatistics(uint64_t*out,uint32_t count){if(out&&count>=7){out[0]=dmaReceived;out[1]=dmaLive;out[2]=dmaReleased;out[3]=dmaRequeued;out[4]=dmaFences;out[5]=dmaHandoffs;out[6]=dmaCPUMaps;}}
void release(uint64_t token){std::lock_guard lock(registryMutex);frames.erase(token);}
void stop(void *handle) {
    auto p = capture(handle);
    if (!p) return;
    p->cancelled = true;
    g_cancellable_cancel(p->cancellable);
    p->wake();
    std::shared_ptr<WindowCaptureSource> source;
    {
        std::lock_guard lock(p->mutex);
        source = p->localWindow;
    }
    if (source) {
        std::lock_guard lock(source->mutex);
        source->changed.notify_all();
    }
}
void close(void *handle){auto p=capture(handle);if(!p)return;stop(handle);if(p->thread.joinable() && p->thread.get_id()!=std::this_thread::get_id())p->thread.join();std::lock_guard lock(registryMutex);captures.erase(reinterpret_cast<uintptr_t>(handle));}
int statistics(void *handle,mine_screen_stats *out){auto p=capture(handle);if(!p || !out)return MINE_CAPTURE_INVALID;std::lock_guard lock(p->mutex);*out=p->stats;return MINE_CAPTURE_OK;}
uint64_t errorMessage(void *handle,char *bytes,uint64_t capacity){auto p=capture(handle);if(!p)return 0;std::lock_guard lock(p->mutex);size_t required=p->message.size()+1;if(bytes&&capacity){size_t length=std::min<uint64_t>(capacity-1,p->message.size());std::memcpy(bytes,p->message.data(),length);bytes[length]=0;}return required;}
} // namespace
uintptr_t screen_capture_symbol(const std::string &name) {
#define ENTRY(suffix,fn) if(name=="_mine_host_capture_screen_" suffix)return reinterpret_cast<uintptr_t>(&fn)
    ENTRY("frame_image",frameImage);ENTRY("gpu_stats",gpuStatistics);
    ENTRY("available",available);ENTRY("create",create);ENTRY("start",start);ENTRY("next",next);ENTRY("frame_copy",copy);ENTRY("frame_release",release);ENTRY("stop",stop);ENTRY("close",close);ENTRY("stats",statistics);ENTRY("error",errorMessage);
#undef ENTRY
    return 0;
}
} // namespace mine
