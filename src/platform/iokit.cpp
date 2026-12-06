// SPDX-License-Identifier: MIT -- Mine's published I/O service catalog, backed by Linux sysfs.
#include "iokit.hpp"
#include "../bridge/ipc.hpp"
#include "../../sdk/include/IOKit/IOReturn.h"
#if !defined(__OHOS__)
#include <mine_gfx.h>
#endif
#ifdef MINE_HAVE_UDEV
#include <libudev.h>
#endif
#include <charconv>
#include <cctype>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <map>
#include <memory>
#include <mutex>
#include <string>
namespace mine {
namespace {
namespace fs=std::filesystem;
#if defined(__OHOS__)
fs::path machineIDPath;
#endif
std::string line(const fs::path &path) { std::ifstream in(path);std::string value;std::getline(in,value);return value; }
bool number(const std::string &text,uint64_t &value) {
    if(text.empty())return false;
    auto result=std::from_chars(text.data(),text.data()+text.size(),value);
    return result.ec==std::errc() && result.ptr==text.data()+text.size();
}
uint32_t pciNumber(const fs::path &path) {
    const std::string input = line(path);
    uint32_t result = 0;
    if (!input.starts_with("0x")) return 0;
    const auto end = input.data() + input.size();
    const auto parsed = std::from_chars(input.data() + 2, end, result, 16);
    return parsed.ec == std::errc() && parsed.ptr == end ? result : 0;
}
void text(char (&out)[128],const std::string &value) { std::snprintf(out,sizeof(out),"%s",value.c_str()); }
struct mine_iokit_info pciEntry(const fs::path &node) {
    struct mine_iokit_info entry{};
    text(entry.class_name, "IOPCIDevice");
    text(entry.name, node.filename().string());
    entry.flags = MINE_IOKIT_PCI;
    if ((pciNumber(node / "class") >> 16) == 3) entry.flags |= MINE_IOKIT_DISPLAY_CONTROLLER;
    return entry;
}
const char *entryName(const struct mine_iokit_info &entry) {
    return (entry.flags & MINE_IOKIT_DISPLAY_CONTROLLER) ? "display" : entry.name;
}
mine_iokit_pci_info pciProperties(const struct mine_iokit_info &entry, const fs::path &node, const fs::path &sysfs) {
    mine_iokit_pci_info pci{};
    pci.registry_id = mine_iokit_catalog_id(&entry);
    pci.vendor = pciNumber(node / "vendor");
    pci.device = pciNumber(node / "device");
    pci.class_code = pciNumber(node / "class");
    pci.revision = pciNumber(node / "revision");
#if !defined(__OHOS__)
    unsigned domain, bus, slot, function;
    if (sysfs == "/sys" && (entry.flags & MINE_IOKIT_DISPLAY_CONTROLLER) &&
        std::sscanf(entry.name, "%x:%x:%x.%x", &domain, &bus, &slot, &function) == 4) {
        mine_gfx_pci_info gpu{};
        if (mine_gfx_pci_device(domain, bus, slot, function, &gpu)) {
            pci.registry_id = gpu.registry_id;
            pci.dedicated_bytes = gpu.dedicated_bytes;
            std::snprintf(pci.model, sizeof(pci.model), "%s", gpu.model);
        }
    }
#endif
    if (!pci.model[0]) {
        std::string model = line(node / "label");
#ifdef MINE_HAVE_UDEV
        if (model.empty() && sysfs == "/sys") {
            std::unique_ptr<udev, decltype(&udev_unref)> context(udev_new(), udev_unref);
            if (context) {
                std::unique_ptr<udev_device, decltype(&udev_device_unref)> device(
                    udev_device_new_from_syspath(context.get(), node.c_str()), udev_device_unref);
                if (device) {
                    const char *label = udev_device_get_property_value(device.get(), "ID_MODEL_FROM_DATABASE");
                    if (label) model = label;
                }
            }
        }
#endif
        std::snprintf(pci.model, sizeof(pci.model), "%s", model.c_str());
    }
    if (!pci.dedicated_bytes) number(line(node / "mem_info_vram_total"), pci.dedicated_bytes);
    return pci;
}
bool conforms(const struct mine_iokit_info &device,const char *name) {
    if(!name)return false;
    if((device.flags&MINE_IOKIT_REGISTRY_ROOT) && !std::strcmp(name,"IOService"))return false;
    if(!std::strcmp(name,device.class_name) || !std::strcmp(name,"IOService") || !std::strcmp(name,"IORegistryEntry") || !std::strcmp(name,"OSObject"))return true;
    bool media=!std::strcmp(device.class_name,"IOMedia") || !std::strcmp(device.class_name,"IOCDMedia");
    return media && (!std::strcmp(name,"IOMedia") || !std::strcmp(name,"IOStorage"));
}
char objectDomain;
char registryDomain;
int mainPort(uint32_t *out) {
    if (!out) return kIOReturnBadArgument;
    *out = MACH_PORT_NULL;
    static std::mutex registryMutex;
    static mach_port_t cached;
    std::lock_guard lock(registryMutex);
    if (cached) {
        int status = ipc_copy_send(cached);
        if (status == KERN_SUCCESS) { *out = cached; return status; }
        if (status != KERN_INVALID_RIGHT && status != KERN_INVALID_NAME) return status;
    }
    try {
        cached = ipc_reference(&registryDomain, std::make_shared<char>());
        *out = cached;
        return cached ? KERN_SUCCESS : kIOReturnNoResources;
    } catch (const std::bad_alloc &) { return kIOReturnNoMemory; }
}
int validMain(uint32_t port) { return ipc_owner(port, &registryDomain) != nullptr; }
struct Object {
    enum Kind { Service,Iterator } kind;
    explicit Object(Kind k):kind(k){}virtual ~Object()=default;
};
struct Service : Object {
    struct mine_iokit_info info;
    fs::path node, sysfs;
    uint32_t display = 0;
    std::once_flag readPCI;
    mine_iokit_pci_info pci{};
    Service(const struct mine_iokit_info &value, fs::path path, fs::path root, uint32_t displayID = 0)
        : Object(Object::Service), info(value), node(std::move(path)), sysfs(std::move(root)), display(displayID) {}
};
struct Iterator : Object {
    std::mutex mutex;std::vector<struct mine_iokit_info> devices;size_t next=0;
    fs::path sysfs;
    Iterator():Object(Object::Iterator){}
};
struct mine_iokit_info rootInfo() {
    struct mine_iokit_info info{};
    text(info.name,"Root");text(info.class_name,"IORegistryEntry");info.flags=MINE_IOKIT_REGISTRY_ROOT;
    return info;
}
int rootEntry(const fs::path &sysfs,uint32_t *out) {
    std::error_code error;
    if(!fs::is_directory(sysfs/"devices",error))return kIOReturnNoDevice;
    *out=ipc_reference(&objectDomain,std::make_shared<Service>(rootInfo(),sysfs/"devices",sysfs), IPC_OTYPE_IOKIT_OBJECT);
    return *out?KERN_SUCCESS:kIOReturnNoResources;
}
std::shared_ptr<Object> object(uint32_t port) { return std::static_pointer_cast<Object>(ipc_owner(port,&objectDomain)); }
#if !defined(__OHOS__) || defined(MINE_OHOS_WINDOW_CLIENT)
int displayService(uint32_t display, uint32_t *out) {
    if (!out) return kIOReturnBadArgument;
    *out = 0;
    static std::mutex mutex;
    static std::map<uint32_t, mach_port_t> services;
    try {
        mine_iokit_display_info details{};
        fs::path connector;
        const bool found = display_registry_lookup(display, details, connector);
        std::lock_guard lock(mutex);
        auto cached = services.find(display);
        if (cached != services.end()) {
            if (found && object(cached->second)) {
                *out = cached->second;
                return KERN_SUCCESS;
            }
            ipc_drop_send(cached->second);
            services.erase(cached);
        }
        if (!found) return kIOReturnNoDevice;
        struct mine_iokit_info info{};
        info.flags = MINE_IOKIT_DISPLAY;
        text(info.class_name, "IOFramebuffer");
        text(info.name, connector.empty() ? "display-" + std::to_string(display) : connector.filename().string());
        std::error_code error;
        fs::path node = connector.empty() ? fs::path() : fs::canonical(connector, error);
        auto inserted = services.emplace(display, 0).first;
        try {
            inserted->second = ipc_reference(&objectDomain, std::make_shared<Service>(info, node, "/sys", display),
                                             IPC_OTYPE_IOKIT_OBJECT);
        } catch (...) {
            services.erase(inserted);
            throw;
        }
        if (!inserted->second) {
            services.erase(inserted);
            return kIOReturnNoResources;
        }
        *out = inserted->second;
        return KERN_SUCCESS;
    } catch (const std::bad_alloc &) { return kIOReturnNoMemory; }
    catch (const fs::filesystem_error &) { return KERN_FAILURE; }
}
int getDisplay(uint32_t port, mine_iokit_display_info *out) {
    if (!out) return kIOReturnBadArgument;
    *out = {};
    auto value = object(port);
    if (!value || value->kind != Object::Service) return KERN_INVALID_NAME;
    const auto service = std::static_pointer_cast<Service>(value);
    if (!service->display) return kIOReturnNoDevice;
    try {
        fs::path connector;
        return display_registry_lookup(service->display, *out, connector) ? KERN_SUCCESS : kIOReturnNoDevice;
    } catch (const std::bad_alloc &) { return kIOReturnNoMemory; }
    catch (const fs::filesystem_error &) { return KERN_FAILURE; }
}
#endif
int match(const char *provider,const char *bsd,const char *name,const uint64_t *id,uint32_t *out) {
    try { return iokit_iterator(iokit_scan("/sys"),provider,bsd,out,"/sys",name,id); }
    catch(const std::bad_alloc &){if(out)*out=0;return kIOReturnNoMemory;}
    catch(const fs::filesystem_error &){if(out)*out=0;return KERN_FAILURE;}
}
int query(const char *provider,const char *bsd,uint32_t *out) { return match(provider,bsd,nullptr,nullptr,out); }
uint32_t next(uint32_t port) {
    auto value=object(port);if(!value || value->kind!=Object::Iterator)return 0;
    auto iter=std::static_pointer_cast<Iterator>(value);std::lock_guard lock(iter->mutex);
    if(iter->next==iter->devices.size())return 0;
    try {
        const auto &entry = iter->devices[iter->next];
        std::error_code ec;
        fs::path node;
        if (!iter->sysfs.empty()) {
            if(entry.flags&MINE_IOKIT_REGISTRY_ROOT)node=iter->sysfs/"devices";
            else {
            const char *type = (entry.flags & MINE_IOKIT_PCI) ? "bus/pci/devices" :
                (entry.flags & MINE_IOKIT_PLATFORM) ? "class/dmi" :
                !std::strcmp(entry.class_name,"IOHIDDevice") ? "class/input" :
                entry.bsd_name[0] ? "class/block" : "class/hwmon";
            node = fs::canonical(iter->sysfs / type / entry.name, ec);
            }
        }
        auto result=ipc_reference(&objectDomain,std::make_shared<Service>(entry,node,iter->sysfs), IPC_OTYPE_IOKIT_OBJECT);
        if(result)++iter->next;
        return result;
    }catch(const std::bad_alloc &){return 0;}
}
int getPCI(uint32_t port, mine_iokit_pci_info *out) {
    if (!out) return kIOReturnBadArgument;
    *out = {};
    auto value = object(port);
    if (!value || value->kind != Object::Service) return KERN_INVALID_NAME;
    auto service = std::static_pointer_cast<Service>(value);
    if (!(service->info.flags & MINE_IOKIT_PCI)) return kIOReturnNoDevice;
    try {
        std::call_once(service->readPCI, [&] { service->pci = pciProperties(service->info, service->node, service->sysfs); });
        *out = service->pci;
        return KERN_SUCCESS;
    } catch (const std::bad_alloc &) { return kIOReturnNoMemory; }
}
int getPlatform(uint32_t port, mine_iokit_platform_info *out) {
    if (!out || out->struct_size!=sizeof(*out) || out->version!=MINE_IOKIT_PLATFORM_INFO_VERSION)
        return kIOReturnBadArgument;
    auto value=object(port);
    if (!value) return KERN_INVALID_NAME;
    if (value->kind!=Object::Service) return kIOReturnNoDevice;
    auto service=std::static_pointer_cast<Service>(value);
    if (!(service->info.flags&MINE_IOKIT_PLATFORM)) return kIOReturnNoDevice;
    try {
        mine_iokit_platform_info result{};
        result.struct_size=sizeof(result);result.version=MINE_IOKIT_PLATFORM_INFO_VERSION;
        auto attribute=[&](const char *name,char *destination,size_t capacity,uint32_t flag) {
            std::string input=line(service->node/name);
            if (input.empty() || input.size()>=capacity || input.find('\0')!=std::string::npos) return;
            std::memcpy(destination,input.data(),input.size());result.flags|=flag;
        };
        attribute("sys_vendor",result.manufacturer,sizeof(result.manufacturer),MINE_IOKIT_PLATFORM_MANUFACTURER);
        attribute("product_name",result.model,sizeof(result.model),MINE_IOKIT_PLATFORM_MODEL);
        attribute("product_version",result.version_name,sizeof(result.version_name),MINE_IOKIT_PLATFORM_VERSION);
        attribute("board_name",result.board_id,sizeof(result.board_id),MINE_IOKIT_PLATFORM_BOARD);
        attribute("product_serial",result.serial,sizeof(result.serial),MINE_IOKIT_PLATFORM_SERIAL);
        std::string uuid=line(service->node/"product_uuid");
        bool valid=uuid.size()==36,nonzero=false,notAllF=false;
        for (size_t i=0;valid && i<uuid.size();++i) {
            if (i==8 || i==13 || i==18 || i==23) {valid=uuid[i]=='-';continue;}
            unsigned char c=static_cast<unsigned char>(uuid[i]);
            valid=std::isxdigit(c)!=0;nonzero|=c!='0';notAllF|=c!='f' && c!='F';
            uuid[i]=static_cast<char>(std::toupper(c));
        }
        if (valid && nonzero && notAllF) {
            std::memcpy(result.uuid,uuid.data(),uuid.size());result.flags|=MINE_IOKIT_PLATFORM_UUID;
        }
        if (service->sysfs == "/sys") {
            if (!(result.flags & MINE_IOKIT_PLATFORM_MODEL)) {
                std::string dt = line("/proc/device-tree/model");
                while (!dt.empty() && dt.back() == '\0') dt.pop_back();
                if (dt.empty()) {
#if defined(__aarch64__)
                    dt = "Mac14,2";
#else
                    dt = "MacPro7,1";
#endif
                }
                if (dt.size() < sizeof(result.model)) {
                    std::memcpy(result.model, dt.data(), dt.size());
                    result.flags |= MINE_IOKIT_PLATFORM_MODEL;
                }
            }
            if (!(result.flags & MINE_IOKIT_PLATFORM_MANUFACTURER)) {
                const char *mfg = "Apple Inc.";
                std::memcpy(result.manufacturer, mfg, std::strlen(mfg));
                result.flags |= MINE_IOKIT_PLATFORM_MANUFACTURER;
            }
            if (!(result.flags & MINE_IOKIT_PLATFORM_UUID)) {
#if defined(__OHOS__)
                const std::string mid = line(machineIDPath);
#else
                const std::string mid = line("/etc/machine-id");
#endif
                if (mid.size() == 32 && mid.find_first_not_of("0123456789abcdefABCDEF") == mid.npos) {
                    std::string formatted = mid.substr(0,8) + "-" + mid.substr(8,4) + "-" +
                        mid.substr(12,4) + "-" + mid.substr(16,4) + "-" + mid.substr(20,12);
                    for (char &c : formatted) c = static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
                    std::memcpy(result.uuid, formatted.data(), formatted.size());
                    result.flags |= MINE_IOKIT_PLATFORM_UUID;
                }
            }
        }
        *out=result;
        return KERN_SUCCESS;
    } catch (const std::bad_alloc &) {return kIOReturnNoMemory;}
}
int info(uint32_t port,struct mine_iokit_info *out) {
    if(!out)return kIOReturnBadArgument;
    *out={};
    auto value=object(port);if(!value)return KERN_INVALID_NAME;
    if(value->kind==Object::Iterator){text(out->class_name,"IOUserIterator");out->flags=MINE_IOKIT_ITERATOR;return KERN_SUCCESS;}
    *out=std::static_pointer_cast<Service>(value)->info;return KERN_SUCCESS;
}
int objectConforms(uint32_t port,const char *name) {
    auto value=object(port);if(!value || !name)return 0;
    if(value->kind==Object::Iterator)return !std::strcmp(name,"IOUserIterator") || !std::strcmp(name,"OSObject");
    return conforms(std::static_pointer_cast<Service>(value)->info,name);
}
struct mine_iokit_info blockInfo(const fs::path &path) {
    struct mine_iokit_info device{};
    const std::string name = path.filename().string();
    text(device.name, name);
    text(device.bsd_name, name);
    text(device.class_name,line(path/"device/type")=="5" ? "IOCDMedia" : "IOMedia");
    uint64_t size;
    if (number(line(path/"size"),size) && size<=UINT64_MAX/512) {
        device.size=size*512; device.flags|=MINE_IOKIT_SIZE;
    }
    const std::string dev=line(path/"dev");
    const size_t colon=dev.find(':');
    uint64_t major, minor;
    if (colon!=std::string::npos && number(dev.substr(0,colon),major) && number(dev.substr(colon+1),minor) &&
        major<=UINT32_MAX && minor<=UINT32_MAX) {
        device.major=major; device.minor=minor; device.flags|=MINE_IOKIT_DEVICE;
    }
    std::error_code ec;
    if (fs::exists(path/"partition",ec)) device.flags|=MINE_IOKIT_PARTITION;
    return device;
}
int parentEntry(uint32_t port, const char *plane, uint32_t *out) {
    if (!out) return kIOReturnBadArgument;
    *out = 0;
    if (!plane) return kIOReturnBadArgument;
    auto value = object(port);
    if (!value || value->kind != Object::Service) return KERN_INVALID_NAME;
    if (std::strcmp(plane, "IOService")) return kIOReturnNoDevice;
    auto service = std::static_pointer_cast<Service>(value);
    if(service->info.flags&MINE_IOKIT_REGISTRY_ROOT)return kIOReturnNoDevice;
    if (service->node.empty()) return kIOReturnNoDevice;
    try {
        /* DMI represents the actual host platform below the registry's root
         * container. The container is not a fabricated hardware device. */
        if(service->info.flags&MINE_IOKIT_PLATFORM)return rootEntry(service->sysfs,out);
        const fs::path root = service->sysfs / "devices";
        for (auto node = service->node.parent_path(); !node.empty() && node != root; node = node.parent_path()) {
            if (node == node.root_path()) break;
            std::error_code ec;
            auto bus = fs::canonical(node/"subsystem", ec).filename().string();
            if (ec) continue;
            struct mine_iokit_info info{};
            if (bus == "block") {
                info = blockInfo(node);
            } else if (bus == "pci") {
                info = pciEntry(node);
            } else {
                text(info.name,node.filename().string());
                text(info.class_name,"IOService");
            }
            *out = ipc_reference(&objectDomain,std::make_shared<Service>(info,node,service->sysfs), IPC_OTYPE_IOKIT_OBJECT);
            return *out ? KERN_SUCCESS : kIOReturnNoResources;
        }
        return rootEntry(service->sysfs,out);
    } catch (const std::bad_alloc &) { return kIOReturnNoMemory; }
}
} // namespace
#if defined(__OHOS__)
void iokit_set_machine_id_path(fs::path path) { machineIDPath = std::move(path); }
#endif
std::vector<struct mine_iokit_info> iokit_scan(const fs::path &sysfs) {
    std::vector<struct mine_iokit_info> devices;std::error_code error;
    if(fs::is_directory(sysfs/"devices",error))devices.push_back(rootInfo());
    error.clear();
    if (fs::is_directory(sysfs/"class/dmi/id",error) || sysfs == "/sys") {
        struct mine_iokit_info platform{};
        text(platform.name,"id");text(platform.class_name,"IOPlatformExpertDevice");
        platform.flags=MINE_IOKIT_PLATFORM;devices.push_back(platform);
    }
    error.clear();
    for(const auto &entry:fs::directory_iterator(sysfs/"class/block",error)){
        std::string name=entry.path().filename().string();if(name.size()>=128)continue;
        devices.push_back(blockInfo(entry.path()));
    }
    error.clear();
    for (const auto &entry:fs::directory_iterator(sysfs/"class/input",error)) {
        std::string event=entry.path().filename().string();
        if (!event.starts_with("event") || event.size()==5 || event.find_first_not_of("0123456789",5)!=std::string::npos) continue;
        struct mine_iokit_info device{};text(device.class_name,"IOHIDDevice");text(device.name,event);text(device.bsd_name,event);
        devices.push_back(device);
    }
    // Publish Apple's ambient-light controller only when the Linux applesmc
    // driver actually exposes its light sensor. Other hardware is not invented.
    error.clear();
    for(const auto &entry:fs::directory_iterator(sysfs/"class/hwmon",error)){
        if(line(entry.path()/"name")!="applesmc" && line(entry.path()/"device/name")!="applesmc")continue;
        if(!fs::exists(entry.path()/"light",error) && !fs::exists(entry.path()/"device/light",error))continue;
        struct mine_iokit_info device={};text(device.name,entry.path().filename().string());text(device.class_name,"AppleLMUController");devices.push_back(device);
    }
    error.clear();
    for (const auto &entry : fs::directory_iterator(sysfs / "bus/pci/devices", error))
        devices.push_back(pciEntry(entry.path()));
    return devices;
}
int iokit_iterator(const std::vector<struct mine_iokit_info> &devices,const char *provider,const char *bsd,uint32_t *out,
                   const fs::path &sysfs, const char *name, const uint64_t *entryID) {
    if(!out)return kIOReturnBadArgument;
    *out=0;
    try {
        auto iter=std::make_shared<Iterator>();
        iter->sysfs=sysfs;
        for (const auto &device : devices) {
            if ((provider && !conforms(device,provider)) || (bsd && std::strcmp(bsd,device.bsd_name)) ||
                (name && std::strcmp(name,entryName(device)))) continue;
            if (entryID) {
                uint64_t id = mine_iokit_catalog_id(&device);
                if (device.flags & MINE_IOKIT_DISPLAY_CONTROLLER)
                    id = pciProperties(device, sysfs / "bus/pci/devices" / device.name, sysfs).registry_id;
                if (id != *entryID) continue;
            }
            iter->devices.push_back(device);
        }
        *out=ipc_reference(&objectDomain,iter,IPC_OTYPE_IOKIT_OBJECT);return *out ? KERN_SUCCESS : kIOReturnNoResources;
    }catch(const std::bad_alloc &){return kIOReturnNoMemory;}
}
uintptr_t iokit_symbol(const std::string &symbol) {
    if(symbol=="_mine_host_iokit_main")return reinterpret_cast<uintptr_t>(&mainPort);
    if(symbol=="_mine_host_iokit_valid_main")return reinterpret_cast<uintptr_t>(&validMain);
    if(symbol=="_mine_host_iokit_parent")return reinterpret_cast<uintptr_t>(&parentEntry);
    if(symbol=="_mine_host_iokit_query")return reinterpret_cast<uintptr_t>(&query);
    if(symbol=="_mine_host_iokit_match")return reinterpret_cast<uintptr_t>(&match);
    if(symbol=="_mine_host_iokit_get_pci")return reinterpret_cast<uintptr_t>(&getPCI);
    if(symbol=="_mine_host_iokit_get_platform")return reinterpret_cast<uintptr_t>(&getPlatform);
    if(symbol=="_mine_host_iokit_next")return reinterpret_cast<uintptr_t>(&next);
    if(symbol=="_mine_host_iokit_info")return reinterpret_cast<uintptr_t>(&info);
    if(symbol=="_mine_host_iokit_conforms")return reinterpret_cast<uintptr_t>(&objectConforms);
#if !defined(__OHOS__) || defined(MINE_OHOS_WINDOW_CLIENT)
    if(symbol=="_mine_host_iokit_display_service")return reinterpret_cast<uintptr_t>(&displayService);
    if(symbol=="_mine_host_iokit_get_display")return reinterpret_cast<uintptr_t>(&getDisplay);
#endif
    return 0;
}
} // namespace mine
