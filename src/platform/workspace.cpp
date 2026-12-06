// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/workspace_abi.h"
#include "../bridge/allocation.hpp"
#include "../bridge/namespace_path.hpp"
#include "../launcher/supervisor.hpp"
#include <gio/gio.h>
#include <gio/gunixmounts.h>
#include <gtk/gtk.h>
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <string_view>
#include <sys/eventfd.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <linux/fs.h>
#include <fcntl.h>
#include <unistd.h>
#include <vector>

#if !GLIB_CHECK_VERSION(2, 84, 0)
#define g_unix_mount_entries_get g_unix_mounts_get
#define g_unix_mount_entry_for g_unix_mount_for
#define g_unix_mount_entry_get_mount_path g_unix_mount_get_mount_path
#define g_unix_mount_entry_get_device_path g_unix_mount_get_device_path
#define g_unix_mount_entry_guess_name g_unix_mount_guess_name
#define g_unix_mount_entry_guess_should_display g_unix_mount_guess_should_display
#endif
namespace mine {
namespace {
char *copyString(const char *s) {
    if (!s) return nullptr;
    size_t n=strlen(s)+1;
    auto *p=static_cast<char *>(guest_malloc(n));
    if (p) memcpy(p,s,n);
    return p;
}
unsigned driveFlags(GDrive *drive) {
    unsigned flags = MINE_VOLUME_MEDIA_REMOVABLE_KNOWN | MINE_VOLUME_EJECTABLE_KNOWN;
    if (g_drive_is_media_removable(drive)) flags |= MINE_VOLUME_MEDIA_REMOVABLE | MINE_VOLUME_REMOVABLE;
    if (g_drive_can_eject(drive)) flags |= MINE_VOLUME_EJECTABLE | MINE_VOLUME_REMOVABLE;
    return flags;
}

unsigned mountFlags(GMount *mount) {
    unsigned flags = MINE_VOLUME_EJECTABLE_KNOWN;
    if (g_mount_can_unmount(mount)) flags |= MINE_VOLUME_UNMOUNTABLE;
    if (g_mount_can_eject(mount)) flags |= MINE_VOLUME_EJECTABLE;
    if (g_mount_is_shadowed(mount)) flags |= MINE_VOLUME_HIDDEN;
    g_autoptr(GDrive) drive = g_mount_get_drive(mount);
    if (drive) flags |= driveFlags(drive);
    return flags;
}

// DiskArbitration also uses the kernel's block-device topology. Resolve the
// same device identity here to associate a kernel-only mount with its GIO drive.
dev_t blockNumber(const char *device) {
    struct stat info{};
    return device && !stat(device, &info) && S_ISBLK(info.st_mode) ? info.st_rdev : 0;
}

std::string blockPath(dev_t device) {
    if (!device) return {};
    std::string link = "/sys/dev/block/" + std::to_string(major(device)) +
                       ":" + std::to_string(minor(device));
    std::unique_ptr<char, decltype(&free)> path(realpath(link.c_str(), nullptr), free);
    return path ? path.get() : "";
}

struct VolumeDrive { std::string device; unsigned flags; };
std::vector<VolumeDrive> connectedDrives(GVolumeMonitor *monitor) {
    g_autolist(GDrive) drives = g_volume_monitor_get_connected_drives(monitor);
    std::vector<VolumeDrive> result;
    for (GList *node = drives; node; node = node->next) {
        auto *drive = G_DRIVE(node->data);
        g_autofree char *device = g_drive_get_identifier(drive, G_DRIVE_IDENTIFIER_KIND_UNIX_DEVICE);
        std::string path = blockPath(blockNumber(device));
        if (!path.empty()) result.push_back({std::move(path), driveFlags(drive)});
    }
    return result;
}

unsigned flagsForBlock(const std::vector<VolumeDrive> &drives, const std::string &block) {
    for (const auto &drive : drives) {
        if (block == drive.device || (block.size() > drive.device.size() &&
            block.compare(0, drive.device.size(), drive.device) == 0 &&
            block[drive.device.size()] == '/')) return drive.flags;
    }
    return 0;
}

std::string unixVolumeName(GUnixMountEntry *entry, dev_t device) {
    if (device) {
        // Read the same device-specific label that DiskArbitration obtains
        // from the udev database. The kernel mount entry identifies the device.
        std::string database = "/run/udev/data/b" + std::to_string(major(device)) +
                               ":" + std::to_string(minor(device));
        g_autofree char *contents = nullptr;
        gsize size = 0;
        if (g_file_get_contents(database.c_str(), &contents, &size, nullptr)) {
            std::string_view remaining(contents, size);
            constexpr std::string_view labelKey = "E:ID_FS_LABEL_ENC=";
            while (!remaining.empty()) {
                size_t end = remaining.find('\n');
                std::string_view line = remaining.substr(0, end);
                if (line.starts_with(labelKey)) {
                    std::string label;
                    line.remove_prefix(labelKey.size());
                    for (size_t i = 0; i < line.size(); ++i) {
                        if (i + 3 < line.size() && line[i] == '\\' && line[i + 1] == 'x') {
                            int high = g_ascii_xdigit_value(line[i + 2]);
                            int low = g_ascii_xdigit_value(line[i + 3]);
                            if (high >= 0 && low >= 0) {
                                label.push_back(static_cast<char>((high << 4) | low));
                                i += 3;
                                continue;
                            }
                        }
                        label.push_back(line[i]);
                    }
                    if (!label.empty() && g_utf8_validate(label.data(), label.size(), nullptr)) return label;
                    break;
                }
                if (end == std::string_view::npos) break;
                remaining.remove_prefix(end + 1);
            }
        }
    }
    g_autofree char *name = g_unix_mount_entry_guess_name(entry);
    return name ? name : "";
}

int fileInfo(const char *path,mine_workspace_info *out) {
    *out={};
    GFile *file=g_file_new_for_path(path);
    GError *error=nullptr;
    GFileInfo *info=g_file_query_info(file,"standard::display-name,standard::content-type",
        G_FILE_QUERY_INFO_NONE,nullptr,&error);
    if (!info) {
        int status=g_error_matches(error,G_IO_ERROR,G_IO_ERROR_NOT_FOUND) ? ENOENT : EIO;
        g_clear_error(&error); g_object_unref(file); return status;
    }
    out->name=copyString(g_file_info_get_display_name(info));
    out->mime=copyString(g_file_info_get_content_type(info));
    GFileInfo *fs=g_file_query_filesystem_info(file,"filesystem::type,filesystem::readonly",nullptr,nullptr);
    if (fs) {
        out->filesystem=copyString(g_file_info_get_attribute_string(fs,G_FILE_ATTRIBUTE_FILESYSTEM_TYPE));
        if (!g_file_info_get_attribute_boolean(fs,G_FILE_ATTRIBUTE_FILESYSTEM_READONLY)) out->flags|=MINE_VOLUME_WRITABLE;
        g_object_unref(fs);
    }
    g_autoptr(GMount) mount = g_file_find_enclosing_mount(file, nullptr, nullptr);
    if (mount) {
        g_autofree char *name = g_mount_get_name(mount);
        out->volume = copyString(name);
        out->flags |= mountFlags(mount);
    }
    if (!out->volume || !(out->flags & MINE_VOLUME_MEDIA_REMOVABLE_KNOWN)) {
        g_autoptr(GUnixMountEntry) entry = g_unix_mount_entry_for(path, nullptr);
        if (entry) {
            try {
                dev_t device = blockNumber(g_unix_mount_entry_get_device_path(entry));
                if (!out->volume) {
                    std::string name = unixVolumeName(entry, device);
                    if (!name.empty()) out->volume = copyString(name.c_str());
                }
                std::string block = blockPath(device);
                if (!block.empty()) {
                    g_autoptr(GVolumeMonitor) monitor = g_volume_monitor_get();
                    out->flags |= flagsForBlock(connectedDrives(monitor), block);
                }
            } catch (const std::bad_alloc &) {
                guest_free(out->name);
                guest_free(out->mime);
                guest_free(out->filesystem);
                guest_free(out->volume);
                *out = {};
                g_object_unref(info);
                g_object_unref(file);
                return ENOMEM;
            }
        }
    }
    g_object_unref(info);g_object_unref(file);return 0;
}
int icon(const char *value,int type,void **png,size_t *length) {
    *png=nullptr;*length=0;
    GIcon *icon=nullptr;
    if (type) {
        char *mime=type==2 ? g_content_type_guess(value,nullptr,0,nullptr) : nullptr;
        icon=g_content_type_get_icon(mime ? mime : value);g_free(mime);
    }
    else {
        GFile *file=g_file_new_for_path(value);
        GFileInfo *info=g_file_query_info(file,G_FILE_ATTRIBUTE_STANDARD_ICON,G_FILE_QUERY_INFO_NONE,nullptr,nullptr);
        if (info) { icon=g_file_info_get_icon(info);if(icon)g_object_ref(icon);g_object_unref(info); }
        g_object_unref(file);
    }
    if (!icon) return ENOENT;
    // An independent theme instance needs no GTK window or desktop event loop.
    // Use the distribution's Adwaita/hicolor assets, including its SVG loader.
    static std::mutex lock;
    std::lock_guard guard(lock);
    GtkIconTheme *theme=gtk_icon_theme_new();gtk_icon_theme_set_custom_theme(theme,"Adwaita");
    GtkIconInfo *info=gtk_icon_theme_lookup_by_gicon(theme,icon,64,GTK_ICON_LOOKUP_FORCE_SIZE);
    GdkPixbuf *pixels=info ? gtk_icon_info_load_icon(info,nullptr) : nullptr;
    gchar *bytes=nullptr;gsize n=0;
    if (pixels && gdk_pixbuf_save_to_buffer(pixels,&bytes,&n,"png",nullptr,nullptr)) {
        *png=guest_malloc(n);
        if (*png) { memcpy(*png,bytes,n);*length=n; }
    }
    g_free(bytes);if(pixels)g_object_unref(pixels);if(info)g_object_unref(info);
    g_object_unref(theme);g_object_unref(icon);return *png ? 0 : ENOENT;
}
int openURI(const char *uri) {
    GError *error=nullptr;
    bool ok=g_app_info_launch_default_for_uri(uri,nullptr,&error);
    g_clear_error(&error);return ok ? 0 : ENOENT;
}
int reveal(const char *const *uris,size_t count) {
    GError *error=nullptr;
    GDBusConnection *bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,&error);
    if (!bus) {g_clear_error(&error);return ENOTCONN;}
    GVariantBuilder array;g_variant_builder_init(&array,G_VARIANT_TYPE("as"));
    for(size_t i=0;i<count;++i)g_variant_builder_add(&array,"s",uris[i]);
    GVariant *reply=g_dbus_connection_call_sync(bus,"org.freedesktop.FileManager1","/org/freedesktop/FileManager1",
        "org.freedesktop.FileManager1","ShowItems",g_variant_new("(ass)",&array,""),nullptr,
        G_DBUS_CALL_FLAGS_NONE,3000,nullptr,&error);
    bool ok=reply!=nullptr;if(reply)g_variant_unref(reply);g_clear_error(&error);g_object_unref(bus);
    return ok ? 0 : EIO;
}
static int gioTrash(const char *path) {
    g_autoptr(GFile) file=g_file_new_for_path(path);
    g_autoptr(GError) error=nullptr;
    if (g_file_trash(file,nullptr,&error)) return 0;
    if (!error || error->domain!=G_IO_ERROR) return EIO;
    switch (error->code) {
        case G_IO_ERROR_NOT_FOUND: return ENOENT;
        case G_IO_ERROR_PERMISSION_DENIED: return EACCES;
        case G_IO_ERROR_NO_SPACE: return ENOSPC;
        case G_IO_ERROR_NOT_DIRECTORY: return ENOTDIR;
        case G_IO_ERROR_READ_ONLY: return EROFS;
        case G_IO_ERROR_NOT_SUPPORTED: return ENOTSUP;
        case G_IO_ERROR_BUSY: return EBUSY;
        default: return EIO;
    }
}

static bool ownedDirectory(const char *path) {
    struct stat info{};
    return lstat(path,&info)==0 && S_ISDIR(info.st_mode) && info.st_uid==geteuid() && !(info.st_mode&0022);
}

static int trashDirectory(const char *path,const char *original,std::string &root,std::string &storedPath) {
    g_autofree char *parent=g_path_get_dirname(path);
    struct stat parentInfo{},home{};
    if (stat(parent,&parentInfo)!=0 || stat(g_get_home_dir(),&home)!=0) return errno;
    if (parentInfo.st_dev==home.st_dev) {
        root=std::string(g_get_user_data_dir())+"/Trash";
        if (g_mkdir_with_parents(root.c_str(),0700)!=0) return errno;
        storedPath=original;
        return 0;
    }
    g_autoptr(GUnixMountEntry) entry=g_unix_mount_entry_for(parent,nullptr);
    const char *mount=entry?g_unix_mount_entry_get_mount_path(entry):nullptr;
    if (!mount || !strcmp(mount,"/")) return EXDEV;
    std::string top=mount,shared=top+"/.Trash";
    std::string uid=std::to_string(geteuid());
    struct stat sharedInfo{};
    if (lstat(shared.c_str(),&sharedInfo)==0 && S_ISDIR(sharedInfo.st_mode) && (sharedInfo.st_mode&S_ISVTX)) {
        std::string candidate=shared+"/"+uid;
        if ((mkdir(candidate.c_str(),0700)==0 || errno==EEXIST) && ownedDirectory(candidate.c_str())) root=std::move(candidate);
    }
    if (root.empty()) {
        root=top+"/.Trash-"+uid;
        if (mkdir(root.c_str(),0700)!=0 && errno!=EEXIST) return errno;
    }
    storedPath=path;
    if (storedPath.starts_with(top+"/")) storedPath.erase(0,top.size()+1);
    return 0;
}

static int trashWithLocation(const char *path,const char *original,char **result) {
    struct stat source{};
    if (lstat(path,&source)!=0) return errno;
    std::string root,originalPath;
    int status=trashDirectory(path,original,root,originalPath);
    if (status) return status;
    if (!ownedDirectory(root.c_str())) return EACCES;
    std::string infoDir=root+"/info",filesDir=root+"/files";
    if ((mkdir(infoDir.c_str(),0700)!=0 && errno!=EEXIST) || (mkdir(filesDir.c_str(),0700)!=0 && errno!=EEXIST)) return errno;
    if (!ownedDirectory(infoDir.c_str()) || !ownedDirectory(filesDir.c_str())) return EACCES;
    if (std::string_view(path)==root || std::string_view(path).starts_with(root+"/")) return EINVAL;
    g_autofree char *escaped=g_uri_escape_string(originalPath.c_str(),"/",FALSE);
    g_autoptr(GDateTime) now=g_date_time_new_now_local();
    g_autofree char *date=now?g_date_time_format(now,"%Y-%m-%dT%H:%M:%S"):nullptr;
    if (!escaped || !date) return EIO;
    std::string content="[Trash Info]\nPath="+std::string(escaped)+"\nDeletionDate="+date+"\n";
    g_autofree char *leaf=g_path_get_basename(path);
    std::string basename=leaf;
    long nameLimit=pathconf(infoDir.c_str(),_PC_NAME_MAX);
    size_t maxName=nameLimit>10?size_t(nameLimit)-10:245;
    bool utf8=g_utf8_validate(basename.c_str(),basename.size(),nullptr);
    for (unsigned attempt=0; attempt<10000; ++attempt) {
        std::string suffix=attempt?"."+std::to_string(attempt):std::string{};
        if (suffix.size()>=maxName) return ENAMETOOLONG;
        size_t length=std::min(basename.size(),maxName-suffix.size());
        if (utf8) while (length<basename.size() && (static_cast<unsigned char>(basename[length])&0xc0)==0x80) --length;
        std::string name=basename.substr(0,length)+suffix;
        std::string info=infoDir+"/"+name+".trashinfo",destination=filesDir+"/"+name;
        // Reserve the metadata filename before attempting an atomic, no-replace move.
        char *location=copyString(destination.c_str());
        if (!location) return ENOMEM;
        int fd=open(info.c_str(),O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
        if (fd<0) {
            status=errno;guest_free(location);
            if (status==EEXIST) continue;
            return status;
        }
        size_t written=0;
        status=0;
        while (written<content.size()) {
            ssize_t count=write(fd,content.data()+written,content.size()-written);
            if (count<0 && errno==EINTR) continue;
            if (count<=0) { status=count<0?errno:EIO;break; }
            written+=size_t(count);
        }
        if (close(fd)!=0 && !status) status=errno;
        if (!status && renameat2(AT_FDCWD,path,AT_FDCWD,destination.c_str(),RENAME_NOREPLACE)!=0) status=errno;
        if (!status) { *result=location;return 0; }
        unlink(info.c_str());guest_free(location);
        if (status!=EEXIST) return status;
    }
    return EEXIST;
}

int trashItem(const char *path,char **result) {
    if (result) *result=nullptr;
    if (!path || !*path) return EINVAL;
    try {
        NamespacePath source(path,AT_FDCWD,false);
        if (source.error()) return darwin_errno(source.error());
        if (!result) return darwin_errno(gioTrash(source.get()));
        g_autofree char *parent=g_path_get_dirname(source.get());
        g_autofree char *leaf=g_path_get_basename(source.get());
        if (!strcmp(leaf,"/") || !strcmp(leaf,".") || !strcmp(leaf,"..")) return EINVAL;
        std::unique_ptr<char,decltype(&free)> directory(realpath(parent,nullptr),free);
        if (!directory) return darwin_errno(errno);
        g_autofree char *absolute=g_build_filename(directory.get(),leaf,nullptr);
        g_autofree char *cwd=path[0]=='/'?nullptr:g_get_current_dir();
        g_autofree char *original=cwd?g_build_filename(cwd,path,nullptr):g_strdup(path);
        return darwin_errno(trashWithLocation(absolute,original,result));
    } catch (const std::bad_alloc &) { return ENOMEM; }
}
int trash(const char *path) {
    return trashItem(path,nullptr);
}
int ejectVolume(const char *path, int force) {
    if (!path || !*path) return darwin_errno(EINVAL);
    NamespacePath resolved(path);
    if (resolved.error()) return darwin_errno(resolved.error());
    g_autoptr(GVolumeMonitor) monitor = g_volume_monitor_get();
    g_autolist(GMount) mounts = g_volume_monitor_get_mounts(monitor);
    for (GList *item = mounts; item; item = item->next) {
        auto *mount = G_MOUNT(item->data);
        g_autoptr(GFile) root = g_mount_get_root(mount);
        g_autofree char *mountPath = g_file_get_path(root);
        if (g_strcmp0(mountPath, resolved.get())) continue;
        g_autoptr(GDrive) drive = g_mount_get_drive(mount);
        const bool wholeDrive = drive && g_drive_can_eject(drive);
        if (!wholeDrive && !g_mount_can_eject(mount)) return darwin_errno(ENOTSUP);
        struct Eject {
            bool done = false;
            GError *error = nullptr;
        } result;
        g_autoptr(GMainContext) context = g_main_context_new();
        g_main_context_push_thread_default(context);
        const auto flags = force ? G_MOUNT_UNMOUNT_FORCE : G_MOUNT_UNMOUNT_NONE;
        if (wholeDrive) {
            g_drive_eject_with_operation(drive, flags, nullptr, nullptr,
                [](GObject *object, GAsyncResult *request, gpointer state) {
                    auto &result = *static_cast<Eject *>(state);
                    g_drive_eject_with_operation_finish(G_DRIVE(object), request, &result.error);
                    result.done = true;
                }, &result);
        } else {
            g_mount_eject_with_operation(mount, flags, nullptr, nullptr,
                [](GObject *object, GAsyncResult *request, gpointer state) {
                    auto &result = *static_cast<Eject *>(state);
                    g_mount_eject_with_operation_finish(G_MOUNT(object), request, &result.error);
                    result.done = true;
                }, &result);
        }
        while (!result.done) g_main_context_iteration(context, TRUE);
        g_main_context_pop_thread_default(context);
        g_autoptr(GError) error = result.error;
        if (!error) return 0;
        if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_BUSY)) return darwin_errno(EBUSY);
        if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_PERMISSION_DENIED)) return darwin_errno(EACCES);
        if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NOT_SUPPORTED)) return darwin_errno(ENOTSUP);
        if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_NOT_MOUNTED)) return darwin_errno(ENOENT);
        return darwin_errno(EIO);
    }
    return darwin_errno(ENOTSUP);
}
int volumes(mine_workspace_volume **out, size_t *count) {
    *out = nullptr;
    *count = 0;
    g_autoptr(GVolumeMonitor) monitor = g_volume_monitor_get();
    g_autolist(GMount) mounts = g_volume_monitor_get_mounts(monitor);
    g_autolist(GUnixMountEntry) entries = g_unix_mount_entries_get(nullptr);
    try {
        struct Row { std::string path, name; unsigned flags; };
        std::vector<Row> rows;
        std::set<std::string> paths;
        auto drives = connectedDrives(monitor);
        for (GList *node = mounts; node; node = node->next) {
            auto *mount = G_MOUNT(node->data);
            g_autoptr(GFile) root = g_mount_get_root(mount);
            g_autofree char *path = g_file_get_path(root);
            g_autofree char *name = g_mount_get_name(mount);
            if (path && paths.insert(path).second)
                rows.push_back({path, name ? name : "", mountFlags(mount)});
        }
        for (GList *node = entries; node; node = node->next) {
            auto *entry = static_cast<GUnixMountEntry *>(node->data);
            const char *path = g_unix_mount_entry_get_mount_path(entry);
            if (!path || paths.contains(path)) continue;
            dev_t device = blockNumber(g_unix_mount_entry_get_device_path(entry));
            bool root = strcmp(path, "/") == 0;
            bool visible = g_unix_mount_entry_guess_should_display(entry);
            // Include actual local block volumes and the root, which desktop
            // GVolumeMonitor may omit. Keep system pseudo mounts out of the list.
            if (!root && !visible && !device) continue;
            unsigned flags = flagsForBlock(drives, blockPath(device));
            if (!root && !visible) flags |= MINE_VOLUME_HIDDEN;
            rows.push_back({path, unixVolumeName(entry, device), flags});
            paths.insert(path);
        }
        if (rows.empty()) return 0;
        auto *values = static_cast<mine_workspace_volume *>(guest_malloc(rows.size() * sizeof(mine_workspace_volume)));
        if (!values) return ENOMEM;
        for (size_t i = 0; i < rows.size(); ++i) {
            const auto &row = rows[i];
            values[i] = {copyString(row.path.c_str()), row.name.empty() ? nullptr : copyString(row.name.c_str()), row.flags};
            if (!values[i].path || (!row.name.empty() && !values[i].name)) {
                for (size_t j = 0; j <= i; ++j) {
                    guest_free(values[j].path);
                    guest_free(values[j].name);
                }
                guest_free(values);
                return ENOMEM;
            }
        }
        *out = values;
        *count = rows.size();
        return 0;
    } catch (const std::bad_alloc &) {
        return ENOMEM;
    }
}
struct Monitor {
    GDBusConnection *bus=nullptr;
    guint subscription=0;
    guint sessionSubscription=0;
    std::atomic<int> observedSessionActive{-1};
    std::optional<bool> sessionActive;
    std::atomic<unsigned> pending{0};
    GVolumeMonitor *volumes=g_volume_monitor_get();
    GUnixMountMonitor *unixMounts=g_unix_mount_monitor_get();
    GFileMonitor *udevData=nullptr;
    std::atomic<bool> volumeChanged{false};
    std::mutex volumeMutex;
    std::deque<std::pair<std::string,std::string>> unmounts;
    Monitor() {
        // The exported list combines desktop mounts, kernel mount entries and
        // udev block labels. Changes in any of those sources invalidate it.
        for (const char *signal : {"mount-added","mount-removed","mount-changed",
                                   "volume-added","volume-removed","volume-changed",
                                   "drive-connected","drive-disconnected","drive-changed"}) {
            g_signal_connect(volumes,signal,G_CALLBACK(+[](GVolumeMonitor *,GObject *,gpointer data) {
                static_cast<Monitor *>(data)->volumeChanged.store(true);
            }),this);
        }
        g_signal_connect(unixMounts,"mounts-changed",G_CALLBACK(+[](GUnixMountMonitor *,gpointer data) {
            static_cast<Monitor *>(data)->volumeChanged.store(true);
        }),this);
        g_autoptr(GFile) database=g_file_new_for_path("/run/udev/data");
        udevData=g_file_monitor_directory(database,G_FILE_MONITOR_NONE,nullptr,nullptr);
        if (udevData)
            g_signal_connect(udevData,"changed",G_CALLBACK(+[](GFileMonitor *,GFile *,GFile *,
                                                              GFileMonitorEvent,gpointer data) {
                static_cast<Monitor *>(data)->volumeChanged.store(true);
            }),this);
        g_signal_connect(volumes,"mount-pre-unmount",G_CALLBACK(+[](GVolumeMonitor *,GMount *mount,gpointer data) {
            auto *monitor = static_cast<Monitor *>(data);
            g_autoptr(GFile) root = g_mount_get_root(mount);
            g_autofree char *path = g_file_get_path(root);
            g_autofree char *name = g_mount_get_name(mount);
            if (!path) return;
            try {
                std::lock_guard guard(monitor->volumeMutex);
                monitor->unmounts.emplace_back(path,name ? name : "");
            } catch (const std::bad_alloc &) {}
        }),this);
        GError *error=nullptr;bus=g_bus_get_sync(G_BUS_TYPE_SYSTEM,nullptr,&error);g_clear_error(&error);
        if (bus) {
            subscription=g_dbus_connection_signal_subscribe(bus,"org.freedesktop.login1",
                "org.freedesktop.login1.Manager",nullptr,"/org/freedesktop/login1",nullptr,
                G_DBUS_SIGNAL_FLAGS_NONE,[](GDBusConnection *,const gchar *,const gchar *,const gchar *,
                    const gchar *name,GVariant *args,gpointer data) {
                    auto *m=static_cast<Monitor *>(data);gboolean entering=FALSE;
                    if(!g_variant_is_of_type(args,G_VARIANT_TYPE("(b)")))return;
                    g_variant_get(args,"(b)",&entering);
                    if(!strcmp(name,"PrepareForSleep"))m->pending|=entering ? MINE_WORKSPACE_SLEEP : MINE_WORKSPACE_WAKE;
                    if(!strcmp(name,"PrepareForShutdown") && entering)m->pending|=MINE_WORKSPACE_SHUTDOWN;
                },this,nullptr);
            watchSession();
        }
    }
    void watchSession() {
        constexpr const char *login = "org.freedesktop.login1";
        g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
            bus, login, "/org/freedesktop/login1", "org.freedesktop.login1.Manager",
            "GetSessionByPID", g_variant_new("(u)", static_cast<guint32>(getpid())),
            G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, 300, nullptr, nullptr);
        if (!reply) return;
        const gchar *path = nullptr;
        g_variant_get(reply, "(&o)", &path);
        constexpr const char *properties = "org.freedesktop.DBus.Properties";
        constexpr const char *sessionInterface = "org.freedesktop.login1.Session";
        sessionSubscription = g_dbus_connection_signal_subscribe(bus, login, properties, "PropertiesChanged",
            path, sessionInterface, G_DBUS_SIGNAL_FLAGS_NONE,
            [](GDBusConnection *, const gchar *, const gchar *, const gchar *, const gchar *, GVariant *args, gpointer data) {
                if (!g_variant_is_of_type(args, G_VARIANT_TYPE("(sa{sv}as)"))) return;
                g_autoptr(GVariant) changed = g_variant_get_child_value(args, 1);
                gboolean active = FALSE;
                if (g_variant_lookup(changed, "Active", "b", &active))
                    static_cast<Monitor *>(data)->observedSessionActive.store(active != FALSE);
            }, this, nullptr);
        g_autoptr(GVariant) property = g_dbus_connection_call_sync(bus, login, path, properties,
            "Get", g_variant_new("(ss)", sessionInterface, "Active"), G_VARIANT_TYPE("(v)"),
            G_DBUS_CALL_FLAGS_NO_AUTO_START, 300, nullptr, nullptr);
        if (property) {
            g_autoptr(GVariant) value = nullptr;
            g_variant_get(property, "(v)", &value);
            if (g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN)) {
                observedSessionActive.store(g_variant_get_boolean(value) != FALSE);
                pollSession();
            }
        }
    }
    unsigned pollSession() {
        const int current = observedSessionActive.load();
        if (current < 0) return 0;
        const bool active = current != 0;
        const bool changed = sessionActive.has_value() && *sessionActive != active;
        sessionActive = active;
        if (!changed) return 0;
        return active ? MINE_WORKSPACE_SESSION_ACTIVE : MINE_WORKSPACE_SESSION_INACTIVE;
    }
    ~Monitor(){
        if (udevData) {
            g_signal_handlers_disconnect_by_data(udevData,this);
            g_object_unref(udevData);
        }
        g_signal_handlers_disconnect_by_data(unixMounts,this);
        g_object_unref(unixMounts);
        g_signal_handlers_disconnect_by_data(volumes,this);
        g_object_unref(volumes);
        if(bus){
            if (sessionSubscription) g_dbus_connection_signal_unsubscribe(bus, sessionSubscription);
            g_dbus_connection_signal_unsubscribe(bus,subscription);
            g_object_unref(bus);
        }
    }
};
void *monitorOpen(){return new Monitor;}
unsigned monitorPoll(void *p) {
    if (!p) return 0;
    for(int i=0;i<32 && g_main_context_pending(nullptr);++i)g_main_context_iteration(nullptr,FALSE);
    auto *m=static_cast<Monitor *>(p);
    unsigned events=m->pending.exchange(0) | m->pollSession();
    if (!m->volumeChanged.exchange(false) && m->udevData)
        events|=MINE_WORKSPACE_VOLUMES_UNCHANGED;
    return events;
}
int monitorTakeUnmount(void *p,char **path,char **name) {
    if (!p || !path || !name) return EINVAL;
    auto &monitor = *static_cast<Monitor *>(p);
    std::lock_guard guard(monitor.volumeMutex);
    if (monitor.unmounts.empty()) return ENOENT;
    const auto &volume = monitor.unmounts.front();
    *path = copyString(volume.first.c_str());
    *name = copyString(volume.second.c_str());
    if (!*path || !*name) {
        guest_free(*path); guest_free(*name);
        *path = *name = nullptr;
        return ENOMEM;
    }
    monitor.unmounts.pop_front();
    return 0;
}
void monitorClose(void *p){delete static_cast<Monitor *>(p);}

constexpr char kwinService[]="org.kde.KWin";
constexpr char desktopPath[]="/VirtualDesktopManager";
constexpr char desktopInterface[]="org.kde.KWin.VirtualDesktopManager";
constexpr char desktopSignal[]="currentChanged";
constexpr char dbusService[]="org.freedesktop.DBus";
constexpr char dbusPath[]="/org/freedesktop/DBus";

struct SpaceEvents {
    int fd=eventfd(0,EFD_NONBLOCK|EFD_CLOEXEC);
    std::string owner,previous;
    std::vector<std::string> identifiers;
    uint64_t current=0;
    std::mutex mutex;
    ~SpaceEvents(){if(fd>=0)close(fd);}
};
// Tokens are stable for a desktop ID for this watch's lifetime, including a
// switch away and back. They do not derive workspace membership from focus.
void recordSpace(SpaceEvents &events,const char *id) {
    if(!id || !*id)return;
    events.previous=id;
    auto found=std::find(events.identifiers.begin(),events.identifiers.end(),id);
    if(found==events.identifiers.end()) {
        events.identifiers.emplace_back(id);
        events.current=events.identifiers.size();
    } else events.current=1+static_cast<uint64_t>(found-events.identifiers.begin());
}
struct SpaceWatch {
    GDBusConnection *bus=nullptr;
    std::shared_ptr<SpaceEvents> events;
    std::string match;
    guint filter=0;
    bool subscribed=false;
    ~SpaceWatch() {
        if(!bus)return;
        if(filter)g_dbus_connection_remove_filter(bus,filter);
        if(subscribed)
            g_dbus_connection_call(bus,dbusService,dbusPath,dbusService,"RemoveMatch",
                g_variant_new("(s)",match.c_str()),nullptr,G_DBUS_CALL_FLAGS_NO_AUTO_START,500,
                nullptr,nullptr,nullptr);
        g_object_unref(bus);
    }
};
GDBusMessage *spaceFilter(GDBusConnection *,GDBusMessage *message,gboolean incoming,gpointer data) {
    auto &events=**static_cast<std::shared_ptr<SpaceEvents> *>(data);
    if(!incoming||g_dbus_message_get_message_type(message)!=G_DBUS_MESSAGE_TYPE_SIGNAL||
       g_strcmp0(g_dbus_message_get_sender(message),events.owner.c_str())||
       g_strcmp0(g_dbus_message_get_path(message),desktopPath)||
       g_strcmp0(g_dbus_message_get_interface(message),desktopInterface)||
       g_strcmp0(g_dbus_message_get_member(message),desktopSignal))
        return message;
    auto *body=g_dbus_message_get_body(message);
    if(!body||!g_variant_is_of_type(body,G_VARIANT_TYPE("(s)")))return message;
    const char *id=nullptr;
    g_variant_get(body,"(&s)",&id);
    std::lock_guard lock(events.mutex);
    if(*id&&events.previous!=id) {
        recordSpace(events,id);
        // GIO's connection worker delivers signals. Never call Guest code here.
        uint64_t one=1;
        while(write(events.fd,&one,sizeof(one))<0&&errno==EINTR){}
    }
    return message;
}
void *spacesOpen() {
    auto watch=std::make_unique<SpaceWatch>();
    watch->bus=g_bus_get_sync(G_BUS_TYPE_SESSION,nullptr,nullptr);
    if(!watch->bus)return nullptr;
    auto *owner=g_dbus_connection_call_sync(watch->bus,dbusService,dbusPath,dbusService,"GetNameOwner",
        g_variant_new("(s)",kwinService),G_VARIANT_TYPE("(s)"),G_DBUS_CALL_FLAGS_NO_AUTO_START,500,nullptr,nullptr);
    if(!owner)return nullptr;
    watch->events=std::make_shared<SpaceEvents>();
    const char *name=nullptr;
    g_variant_get(owner,"(&s)",&name);
    if(g_dbus_is_unique_name(name))watch->events->owner=name;
    g_variant_unref(owner);
    if(watch->events->owner.empty()||watch->events->fd<0)return nullptr;
    watch->match="type='signal',sender='"+watch->events->owner+"',path='"+desktopPath+
        "',interface='"+desktopInterface+"',member='"+desktopSignal+"'";
    auto *retained=new std::shared_ptr<SpaceEvents>(watch->events);
    watch->filter=g_dbus_connection_add_filter(watch->bus,spaceFilter,retained,
        [](gpointer p){delete static_cast<std::shared_ptr<SpaceEvents> *>(p);});
    auto *reply=g_dbus_connection_call_sync(watch->bus,dbusService,dbusPath,dbusService,"AddMatch",
        g_variant_new("(s)",watch->match.c_str()),G_VARIANT_TYPE_UNIT,G_DBUS_CALL_FLAGS_NO_AUTO_START,500,nullptr,nullptr);
    if(!reply)return nullptr;
    g_variant_unref(reply);
    watch->subscribed=true;
    // Subscribe before obtaining the initial property, so a desktop change
    // during setup is not lost. A signal received meanwhile is newer than
    // the initial snapshot and must keep its identity.
    reply=g_dbus_connection_call_sync(watch->bus,watch->events->owner.c_str(),desktopPath,
        "org.freedesktop.DBus.Properties","Get",g_variant_new("(ss)",desktopInterface,"current"),
        G_VARIANT_TYPE("(v)"),G_DBUS_CALL_FLAGS_NO_AUTO_START,500,nullptr,nullptr);
    if(reply) {
        GVariant *value=nullptr;
        g_variant_get(reply,"(v)",&value);
        if(value && g_variant_is_of_type(value,G_VARIANT_TYPE_STRING)) {
            std::lock_guard lock(watch->events->mutex);
            if(watch->events->previous.empty())recordSpace(*watch->events,g_variant_get_string(value,nullptr));
        }
        if(value)g_variant_unref(value);
        g_variant_unref(reply);
    }
    return watch.release();
}
int spacesFD(void *p){return p?static_cast<SpaceWatch *>(p)->events->fd:-1;}
void spacesClose(void *p){delete static_cast<SpaceWatch *>(p);}
} // namespace
uint64_t active_workspace_token() {
    static const std::unique_ptr<SpaceWatch> watch(static_cast<SpaceWatch *>(spacesOpen()));
    if(!watch)return 0;
    std::lock_guard lock(watch->events->mutex);
    return watch->events->current;
}
uintptr_t workspace_symbol(const std::string &name) {
#define ENTRY(s,f) if(name=="_mine_host_workspace_" s)return reinterpret_cast<uintptr_t>(&f)
    ENTRY("file",fileInfo);ENTRY("icon",icon);ENTRY("open",openURI);ENTRY("reveal",reveal);
    ENTRY("trash",trash);ENTRY("trash_item",trashItem);ENTRY("volumes",volumes);ENTRY("monitor_open",monitorOpen);
    ENTRY("eject",ejectVolume);
    ENTRY("monitor_poll",monitorPoll);ENTRY("monitor_take_unmount",monitorTakeUnmount);
    ENTRY("monitor_close",monitorClose);
    ENTRY("spaces_open",spacesOpen);ENTRY("spaces_fd",spacesFD);ENTRY("spaces_close",spacesClose);
#undef ENTRY
    return 0;
}
} // namespace mine
