/* Public WPEPlatform view; producer buffers remain leased until Native reports
 * a submitted presentation and completion of every GPU consumer fence. */
typedef struct {WPEView parent;} MineWebView;
typedef struct {WPEViewClass parent;} MineWebViewClass;
typedef struct {WPEDisplay parent;WPEDisplay *device;} MineWebDisplay;
typedef struct {WPEDisplayClass parent;} MineWebDisplayClass;
typedef struct {WPEToplevel parent;} MineWebToplevel;
typedef struct {WPEToplevelClass parent;} MineWebToplevelClass;
G_DEFINE_TYPE(MineWebView,mine_web_view,WPE_TYPE_VIEW)
G_DEFINE_TYPE(MineWebDisplay,mine_web_display,WPE_TYPE_DISPLAY)
G_DEFINE_TYPE(MineWebToplevel,mine_web_toplevel,WPE_TYPE_TOPLEVEL)
typedef struct {WPEView *view;WPEBuffer *buffer;gboolean presented;} MineWebBuffer;
static void buffer_free(gpointer value){MineWebBuffer *buffer=value;g_object_unref(buffer->buffer);g_object_unref(buffer->view);g_free(buffer);}
static gboolean render_buffer(WPEView *view,WPEBuffer *buffer,const WPERectangle *damage,guint count,GError **error) {
    (void)damage;(void)count;
    Session *session=g_object_get_data(G_OBJECT(view),"mine-session");
    if(!session||session->disconnected)return FALSE;
    if(WPE_IS_BUFFER_SHM(buffer)) {
        WPEBufferSHM *memory=WPE_BUFFER_SHM(buffer);
        int width=wpe_buffer_get_width(buffer),height=wpe_buffer_get_height(buffer);
        size_t length=0;const void *data=g_bytes_get_data(wpe_buffer_shm_get_data(memory),&length);
        guint stride=wpe_buffer_shm_get_stride(memory);
        if(wpe_buffer_shm_get_format(memory)!=WPE_PIXEL_FORMAT_ARGB8888||width<=0||height<=0||
           stride<(guint)width*4||length<(size_t)stride*height)return FALSE;
        cairo_surface_t *source=cairo_image_surface_create_for_data((unsigned char*)data,CAIRO_FORMAT_ARGB32,width,height,stride);
        cairo_surface_t *image=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,session->width,session->height);
        cairo_t *paint=cairo_create(image);cairo_scale(paint,(double)session->width/width,(double)session->height/height);
        cairo_set_source_surface(paint,source,0,0);cairo_paint(paint);cairo_destroy(paint);cairo_surface_destroy(source);cairo_surface_flush(image);
        publish_pixels(session,image,session->width,session->height,0,FALSE);cairo_surface_destroy(image);
        wpe_view_buffer_rendered(view,buffer);wpe_view_buffer_released(view,buffer);
        ++session->shm_frames;
        if(g_getenv("MINE_TRACE_GPU_UI"))g_printerr("mine: browser SHM CPU fallback frames=%llu physical=%dx%d CSS=%ux%u\n",(unsigned long long)session->shm_frames,width,height,session->width,session->height);
        return TRUE;
    }
    if(!WPE_IS_BUFFER_DMA_BUF(buffer)) {
        g_set_error_literal(error,G_IO_ERROR,G_IO_ERROR_NOT_SUPPORTED,"WPE renderer buffer format unavailable");
        stop_session(session);return FALSE;
    }
    WPEBufferDMABuf *image=WPE_BUFFER_DMA_BUF(buffer);struct mine_web_frame_wire wire={0};
    wire.magic=MINE_WEB_FRAME_MAGIC;wire.struct_size=sizeof(wire);if(!++session->frame_serial)++session->frame_serial;wire.serial=session->frame_serial;
    wire.width=wpe_buffer_get_width(buffer);wire.height=wpe_buffer_get_height(buffer);
    wire.css_width=wpe_view_get_width(view);wire.css_height=wpe_view_get_height(view);
    wire.fourcc=wpe_buffer_dma_buf_get_format(image);wire.planes=wpe_buffer_dma_buf_get_n_planes(image);wire.modifier=wpe_buffer_dma_buf_get_modifier(image);
    WPEDRMDevice *device=wpe_display_get_drm_device(wpe_view_get_display(view));struct stat info;
    if(!device||stat(wpe_drm_device_get_render_node(device),&info)||wire.planes<1||wire.planes>4) {
        g_set_error_literal(error,G_IO_ERROR,G_IO_ERROR_NOT_SUPPORTED,"WPE DMA-BUF device identity unavailable");stop_session(session);return FALSE;
    }
    wire.render_major=major(info.st_rdev);wire.render_minor=minor(info.st_rdev);
    int descriptors[5];unsigned descriptor_count=wire.planes;
    for(unsigned i=0;i<wire.planes;++i){descriptors[i]=wpe_buffer_dma_buf_get_fd(image,i);wire.offsets[i]=wpe_buffer_dma_buf_get_offset(image,i);wire.strides[i]=wpe_buffer_dma_buf_get_stride(image,i);}
    int fence=wpe_buffer_get_rendering_fence(buffer);
    if(fence<0){g_set_error_literal(error,G_IO_ERROR,G_IO_ERROR_NOT_SUPPORTED,"WPE producer native fence unavailable");stop_session(session);return FALSE;}
    wire.flags=MINE_WEB_FRAME_HAS_FENCE;descriptors[descriptor_count++]=fence;
    struct mine_web_session_packet packet={MINE_WEB_DMABUF,0,0,sizeof(wire)};
    if(!send_all(&packet,sizeof(packet))){session->disconnected=TRUE;stop_session(session);return FALSE;}
    char ancillary[CMSG_SPACE(sizeof(int)*5)]={0};struct iovec vector={&wire,sizeof(wire)};
    struct msghdr message={0};message.msg_iov=&vector;message.msg_iovlen=1;message.msg_control=ancillary;message.msg_controllen=CMSG_SPACE(descriptor_count*sizeof(int));
    struct cmsghdr *item=CMSG_FIRSTHDR(&message);item->cmsg_level=SOL_SOCKET;item->cmsg_type=SCM_RIGHTS;item->cmsg_len=CMSG_LEN(descriptor_count*sizeof(int));memcpy(CMSG_DATA(item),descriptors,descriptor_count*sizeof(int));
    ssize_t bytes;do{bytes=sendmsg(STDOUT_FILENO,&message,MSG_NOSIGNAL);}while(bytes<0&&errno==EINTR);
    if(bytes<=0||((size_t)bytes<sizeof(wire)&&!send_all((char*)&wire+bytes,sizeof(wire)-bytes))){session->disconnected=TRUE;stop_session(session);return FALSE;}
    MineWebBuffer *held=g_new0(MineWebBuffer,1);held->view=g_object_ref(view);held->buffer=g_object_ref(buffer);
    g_hash_table_insert(session->frames,g_memdup2(&wire.serial,sizeof(wire.serial)),held);
    if(g_getenv("MINE_TRACE_GPU_UI"))g_printerr("mine: browser DMA-BUF serial=%llu physical=%ux%u CSS=%ux%u planes=%u DRM=%u:%u CPU-readback=0\n",(unsigned long long)wire.serial,wire.width,wire.height,wire.css_width,wire.css_height,wire.planes,wire.render_major,wire.render_minor);
    return TRUE;
}
static gboolean frame_acknowledged(Session *session,uint32_t operation,const char *bytes,uint32_t length) {
    if(length!=sizeof(uint64_t))return FALSE;uint64_t serial;memcpy(&serial,bytes,sizeof(serial));
    MineWebBuffer *buffer=g_hash_table_lookup(session->frames,&serial);if(!buffer)return FALSE;
    if(operation==MINE_WEB_FRAME_PRESENTED&&!buffer->presented){buffer->presented=TRUE;++session->frame_rendered;wpe_view_buffer_rendered(buffer->view,buffer->buffer);}
    else if(operation==MINE_WEB_FRAME_RELEASED&&buffer->presented){++session->frame_released;wpe_view_buffer_released(buffer->view,buffer->buffer);g_hash_table_remove(session->frames,&serial);}
    else return FALSE;
    if(g_getenv("MINE_TRACE_GPU_UI"))g_printerr("mine: browser frame ack=%u serial=%llu outstanding=%u\n",operation,(unsigned long long)serial,g_hash_table_size(session->frames));
    return TRUE;
}
static gboolean can_map(WPEView *view){(void)view;return TRUE;}
static void mine_web_view_class_init(MineWebViewClass *klass){WPEViewClass *view=WPE_VIEW_CLASS(klass);view->render_buffer=render_buffer;view->can_be_mapped=can_map;}
static void mine_web_view_init(MineWebView *view){(void)view;}
static gboolean resize_top(WPEToplevel *top,int width,int height){wpe_toplevel_resized(top,width,height);return TRUE;}
static void mine_web_toplevel_class_init(MineWebToplevelClass *klass){WPE_TOPLEVEL_CLASS(klass)->resize=resize_top;}
static void mine_web_toplevel_init(MineWebToplevel *top){(void)top;}
static gboolean explicit_sync(WPEDisplay *display){(void)display;return TRUE;}
static gboolean connect_display(WPEDisplay *display,GError **error){return wpe_display_connect(((MineWebDisplay*)display)->device,error);}
static gpointer get_egl(WPEDisplay *display,GError **error){return wpe_display_get_egl_display(((MineWebDisplay*)display)->device,error);}
static WPEDRMDevice *get_drm(WPEDisplay *display){return wpe_display_get_drm_device(((MineWebDisplay*)display)->device);}
static WPEBufferFormats *get_formats(WPEDisplay *display){WPEBufferFormats *formats=wpe_display_get_preferred_buffer_formats(((MineWebDisplay*)display)->device);return formats?g_object_ref(formats):NULL;}
static WPEKeymap *get_keymap(WPEDisplay *display){return wpe_display_get_keymap(((MineWebDisplay*)display)->device);}
static WPEView *create_view(WPEDisplay *display){return g_object_new(mine_web_view_get_type(),"display",display,NULL);}
static WPEToplevel *create_top(WPEDisplay *display,guint max_views){return g_object_new(mine_web_toplevel_get_type(),"display",display,"max-views",max_views,NULL);}
static void display_dispose(GObject *object){g_clear_object(&((MineWebDisplay*)object)->device);G_OBJECT_CLASS(mine_web_display_parent_class)->dispose(object);}
static void mine_web_display_class_init(MineWebDisplayClass *klass){
    WPEDisplayClass *display=WPE_DISPLAY_CLASS(klass);display->connect=connect_display;display->get_egl_display=get_egl;display->get_drm_device=get_drm;
    display->get_preferred_buffer_formats=get_formats;display->get_keymap=get_keymap;display->create_view=create_view;display->create_toplevel=create_top;display->use_explicit_sync=explicit_sync;
    G_OBJECT_CLASS(klass)->dispose=display_dispose;
}
static void mine_web_display_init(MineWebDisplay *display){(void)display;}
static WPEDisplay *create_display(const char *node) {
    GError *error=NULL;WPEDisplay *device=wpe_display_headless_new_for_device(node&&*node?node:NULL,&error);
    if(!device){g_printerr("mine-web-render-wpe: %s\n",error?error->message:"WPE headless device unavailable");g_clear_error(&error);return NULL;}
    MineWebDisplay *display=g_object_new(mine_web_display_get_type(),NULL);display->device=device;
    if(!wpe_display_connect(WPE_DISPLAY(display),&error)){g_printerr("mine-web-render-wpe: %s\n",error?error->message:"WPE display connection failed");g_clear_error(&error);g_object_unref(display);return NULL;}
    wpe_display_set_available_input_devices(WPE_DISPLAY(display),WPE_AVAILABLE_INPUT_DEVICE_MOUSE|WPE_AVAILABLE_INPUT_DEVICE_KEYBOARD);
    return WPE_DISPLAY(display);
}
static void mine_web_configure(WebKitSettings *settings,uint32_t options,gboolean accelerated) {
    (void)accelerated;
    webkit_settings_set_enable_javascript(settings,!(options&MINE_WEB_DISABLE_JAVASCRIPT));
    webkit_settings_set_enable_fullscreen(settings, !(options & MINE_WEB_DISABLE_FULLSCREEN));
    webkit_settings_set_auto_load_images(settings,!(options&MINE_WEB_DISABLE_IMAGES));
    webkit_settings_set_javascript_can_open_windows_automatically(settings,!(options&MINE_WEB_DISABLE_SCRIPT_WINDOWS));
}
