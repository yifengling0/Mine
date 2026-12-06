// SPDX-License-Identifier: MIT
#include "disk_image.hpp"

#include "CPP/Common/MyWindows.h"
#include "CPP/Common/MyInitGuid.h"
#include "CPP/Common/MyCom.h"
#include "CPP/7zip/Archive/IArchive.h"

#include <cerrno>
#include <codecvt>
#include <fcntl.h>
#include <locale>
#include <map>
#include <set>
#include <stdexcept>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

extern "C" HRESULT CreateObject(const GUID *, const GUID *, void **);

namespace mine::ohos {
namespace {
namespace fs = std::filesystem;

constexpr GUID format(unsigned char id) {
    return {0x23170f69, 0x40c1, 0x278a, {0x10, 0, 0, 1, 0x10, id, 0, 0}};
}

void require(bool ok, const char *message) {
    if (!ok) throw std::runtime_error(message);
}

class ImageInput final : public IInStream, public CMyUnknownImp {
    Z7_IFACES_IMP_UNK_2(ISequentialInStream, IInStream)
public:
    explicit ImageInput(int fd) : fd_(fd) {}
private:
    int fd_;
};

Z7_COM7F_IMF(ImageInput::Read(void *buffer, UInt32 size, UInt32 *processed)) {
    if (processed) *processed = 0;
    ssize_t count;
    do { count = read(fd_, buffer, size); } while (count < 0 && errno == EINTR);
    if (count < 0) return E_FAIL;
    if (processed) *processed = static_cast<UInt32>(count);
    return S_OK;
}

Z7_COM7F_IMF(ImageInput::Seek(Int64 offset, UInt32 origin, UInt64 *position)) {
    const auto result = lseek(fd_, offset, static_cast<int>(origin));
    if (result < 0) return E_FAIL;
    if (position) *position = static_cast<UInt64>(result);
    return S_OK;
}

CMyComPtr<IInArchive> openArchive(unsigned char type, IInStream *stream) {
    const auto id = format(type);
    CMyComPtr<IInArchive> archive;
    require(CreateObject(&id, &IID_IInArchive, reinterpret_cast<void **>(&archive)) == S_OK,
            "无法初始化磁盘镜像读取器");
    const UInt64 scanLimit = 0;
    if (stream->Seek(0, STREAM_SEEK_SET, nullptr) != S_OK ||
        archive->Open(stream, &scanLimit, nullptr) != S_OK) archive.Release();
    return archive;
}

struct Property {
    PROPVARIANT value{};
    Property(IInArchive &archive, UInt32 index, PROPID key) {
        require(archive.GetProperty(index, key, &value) == S_OK, "无法读取磁盘镜像中的文件属性");
    }
    ~Property() { VariantClear(&value); }
    Property(const Property &) = delete;
    Property &operator=(const Property &) = delete;

    std::string string() const {
        if (value.vt != VT_BSTR || !value.bstrVal) return {};
        const auto length = SysStringLen(value.bstrVal);
        require(length <= 4096, "磁盘镜像中的路径太长");
        return std::wstring_convert<std::codecvt_utf8<wchar_t>>{}.to_bytes(
            value.bstrVal, value.bstrVal + length);
    }
    bool boolean() const { return value.vt == VT_BOOL && value.boolVal != VARIANT_FALSE; }
    UInt64 size() const {
        require(value.vt == VT_UI8 || value.vt == VT_UI4, "磁盘镜像缺少文件大小");
        return value.vt == VT_UI4 ? value.ulVal : value.uhVal.QuadPart;
    }
    mode_t mode() const { return value.vt == VT_UI4 ? value.ulVal : 0; }
};

bool validRelativePath(const fs::path &path) {
    const auto &name = path.native();
    if (path.empty() || path.is_absolute() || name.find('\\') != std::string::npos ||
        name.find('\0') != std::string::npos) return false;
    for (const auto &component : path) {
        if (component.empty() || component == "." || component == "..") return false;
    }
    return true;
}

struct Entry {
    UInt32 index;
    fs::path path;
};

struct ImageEntries {
    std::vector<Entry> entries;
    std::set<fs::path> apps;
};

ImageEntries findApplications(IInArchive &archive) {
    UInt32 count = 0;
    require(archive.GetNumberOfItems(&count) == S_OK && count <= 250000, "磁盘镜像中的文件过多");
    ImageEntries result;
    for (UInt32 index = 0; index < count; ++index) {
        const fs::path path = Property(archive, index, kpidPath).string();
        if (path.empty() || Property(archive, index, kpidIsAltStream).boolean()) continue;
        fs::path candidate;
        for (const auto &part : path) {
            candidate /= part;
            if (part.extension() == ".app") break;
        }
        if (candidate.extension() != ".app") continue;
        require(validRelativePath(path), "磁盘镜像中的应用路径无效");
        if (path.lexically_relative(candidate) == "Contents/Info.plist") result.apps.insert(candidate);
        result.entries.push_back({index, path});
    }
    return result;
}

class OutputFile final : public ISequentialOutStream, public CMyUnknownImp {
    Z7_IFACES_IMP_UNK_1(ISequentialOutStream)
public:
    OutputFile(const fs::path &path, UInt64 size, mode_t mode)
        : fd_(open(path.c_str(), O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, mode)), remaining_(size) {}
    ~OutputFile() { if (fd_ >= 0) close(fd_); }
    bool opened() const { return fd_ >= 0; }
    bool finish() {
        const int error = close(fd_);
        fd_ = -1;
        return error == 0 && remaining_ == 0;
    }
private:
    int fd_;
    UInt64 remaining_;
};

Z7_COM7F_IMF(OutputFile::Write(const void *buffer, UInt32 size, UInt32 *processed)) {
    if (processed) *processed = 0;
    if (size > remaining_) return E_FAIL;
    ssize_t count;
    do { count = write(fd_, buffer, size); } while (count < 0 && errno == EINTR);
    if (count < 0) return E_FAIL;
    remaining_ -= static_cast<UInt64>(count);
    if (processed) *processed = static_cast<UInt32>(count);
    return S_OK;
}

struct File {
    fs::path path;
    UInt64 size;
    mode_t mode;
};

class ExtractFiles final : public IArchiveExtractCallback, public CMyUnknownImp {
    Z7_IFACES_IMP_UNK_2(IArchiveExtractCallback, IProgress)
public:
    explicit ExtractFiles(const std::map<UInt32, File> &files) : files_(files) {}
    bool complete() const { return completed_ == files_.size(); }
private:
    const std::map<UInt32, File> &files_;
    CMyComPtr<ISequentialOutStream> stream_;
    OutputFile *file_ = nullptr;
    std::size_t completed_ = 0;
};

Z7_COM7F_IMF(ExtractFiles::SetTotal(UInt64)) { return S_OK; }
Z7_COM7F_IMF(ExtractFiles::SetCompleted(const UInt64 *)) { return S_OK; }
Z7_COM7F_IMF(ExtractFiles::PrepareOperation(Int32)) { return S_OK; }

Z7_COM7F_IMF(ExtractFiles::GetStream(UInt32 index, ISequentialOutStream **stream, Int32 askMode)) {
    *stream = nullptr;
    if (askMode != NArchive::NExtract::NAskMode::kExtract) return S_OK;
    const auto item = files_.find(index);
    if (item == files_.end() || file_) return E_FAIL;
    const auto &file = item->second;
    file_ = new OutputFile(file.path, file.size, file.mode);
    stream_ = file_;
    if (!file_->opened()) return E_FAIL;
    *stream = stream_.Interface();
    (*stream)->AddRef();
    return S_OK;
}

Z7_COM7F_IMF(ExtractFiles::SetOperationResult(Int32 result)) {
    if (result != NArchive::NExtract::NOperationResult::kOK || !file_ || !file_->finish()) return E_FAIL;
    file_ = nullptr;
    stream_.Release();
    ++completed_;
    return S_OK;
}

void extractBundle(IInArchive &volume, const ImageEntries &entries, const fs::path &app,
                   const fs::path &destination) {
    std::set<fs::path> seen;
    std::map<UInt32, File> files;
    std::vector<std::pair<fs::path, std::string>> links;
    const auto capacity = fs::space(destination.parent_path()).available;
    UInt64 used = 0;
    for (const auto &entry : entries.entries) {
        const auto relative = entry.path.lexically_relative(app);
        if (relative.empty() || *relative.begin() == ".." || relative == ".") continue;
        require(seen.insert(relative).second, "磁盘镜像中的应用包含重复路径");
        const auto target = destination / relative;
        if (Property(volume, entry.index, kpidIsDir).boolean()) {
            fs::create_directories(target);
            continue;
        }
        fs::create_directories(target.parent_path());
        const auto mode = Property(volume, entry.index, kpidPosixAttrib).mode();
        const auto link = Property(volume, entry.index, kpidSymLink).string();
        if (S_ISLNK(mode) || !link.empty()) {
            links.emplace_back(target, link);
            if (!link.empty()) continue;
        } else {
            require(!(mode & S_IFMT) || S_ISREG(mode), "磁盘镜像中的应用包含不支持的文件类型");
        }
        const auto size = Property(volume, entry.index, kpidSize).size();
        require(size <= capacity - used && (!S_ISLNK(mode) || size <= 4096), "磁盘镜像内容超出可用空间或链接大小限制");
        used += size;
        files.emplace(entry.index, File{target, size, static_cast<mode_t>(0600 | (mode & 0755))});
    }
    std::vector<UInt32> indices;
    for (const auto &[index, file] : files) indices.push_back(index);
    auto *callback = new ExtractFiles(files);
    CMyComPtr<IArchiveExtractCallback> owner(callback);
    require(!indices.empty() && volume.Extract(indices.data(), static_cast<UInt32>(indices.size()), 0, owner) == S_OK &&
            callback->complete(), "无法完整提取磁盘镜像中的应用");

    // Install symlinks only after all file writes have finished.
    for (auto &[target, link] : links) {
        if (link.empty()) {
            const int fd = open(target.c_str(), O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
            require(fd >= 0, "无法读取磁盘镜像中的符号链接");
            char bytes[4097];
            const auto count = read(fd, bytes, sizeof(bytes));
            close(fd);
            require(count > 0 && count <= 4096, "磁盘镜像中的符号链接无效");
            link.assign(bytes, static_cast<std::size_t>(count));
            fs::remove(target);
        }
        require(!link.empty() && link.find('\0') == std::string::npos && !fs::path(link).is_absolute(),
                "应用内符号链接指向包外");
        fs::create_symlink(link, target);
    }
}
}

fs::path extractDiskImageApplication(int fd, const fs::path &applications) {
    CMyComPtr<IInStream> image(new ImageInput(fd));
    auto disk = openArchive(0xe4, image);
    require(disk, "无法读取此 DMG，请使用未加密的 macOS 应用磁盘镜像");
    CMyComPtr<IInArchiveGetStream> partitions;
    UInt32 count = 0;
    require(disk.QueryInterface(IID_IInArchiveGetStream, &partitions) == S_OK &&
            disk->GetNumberOfItems(&count) == S_OK, "无法读取 DMG 分区");

    CMyComPtr<IInArchive> selectedVolume;
    ImageEntries selectedEntries;
    for (UInt32 index = 0; index < count; ++index) {
        CMyComPtr<ISequentialInStream> stream;
        CMyComPtr<IInStream> partition;
        if (partitions->GetStream(index, &stream) != S_OK || !stream ||
            stream.QueryInterface(IID_IInStream, &partition) != S_OK) continue;
        auto volume = openArchive(0xc3, partition); // APFS
        if (!volume) volume = openArchive(0xe3, partition); // HFS+
        if (!volume) continue;
        auto entries = findApplications(*volume.Interface());
        if (entries.apps.empty()) continue;
        require(!selectedVolume && entries.apps.size() == 1, "此 DMG 包含多个应用，请选择解包后的 .app 文件夹");
        selectedVolume = volume;
        selectedEntries = std::move(entries);
    }
    require(selectedVolume, "DMG 内没有可导入的 .app 应用，请确认下载的是 macOS 应用");
    const auto &app = *selectedEntries.apps.begin();
    const auto destination = applications / app.filename();
    extractBundle(*selectedVolume.Interface(), selectedEntries, app, destination);
    return destination;
}
}
