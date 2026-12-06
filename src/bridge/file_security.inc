// SPDX-License-Identifier: MIT -- hold one inode across ownership, ACL and mode updates.
class SecurityFile {
    int fd=-1;
  public:
    struct stat status{};
    std::string reference;
    ~SecurityFile(){if(fd>=0)::close(fd);}
    int open(const char *path,unsigned nofollow) {
        if(!path || nofollow>1)return fail(EINVAL);
        NamespacePath name(path,AT_FDCWD,!nofollow,fileSecurityRoot());
        if(name.error())return fail(name.error());
        fd=::open(name.get(),O_PATH|O_CLOEXEC|(nofollow?O_NOFOLLOW:0));
        if(fd<0 || ::fstat(fd,&status)<0)return fail();
        reference="/proc/self/fd/"+std::to_string(fd);
        return 0;
    }
    int snapshot(mine_file_security &info,void *bytes,size_t size) const {
        info={MINE_SEC_OWNER|MINE_SEC_GROUP|MINE_SEC_MODE,status.st_uid,status.st_gid,
              uint32_t(status.st_mode&07777),0};
        if(S_ISLNK(status.st_mode))return 0;
        auto n=::getxattr(reference.c_str(),"system.posix_acl_access",bytes,size);
        if(n<0 && (errno==ENOTSUP || errno==EOPNOTSUPP))return 0;
        if(n<0 && errno!=ENODATA)return fail();
        info.fields|=MINE_SEC_ACL;
        if(n>0)info.acl_size=static_cast<uint32_t>(n);
        return 0;
    }
    int owner(uid_t uid,gid_t gid) const {
        if(S_ISLNK(status.st_mode))return ::fchownat(fd,"",uid,gid,AT_EMPTY_PATH|AT_SYMLINK_NOFOLLOW);
        return ::chown(reference.c_str(),uid,gid);
    }
    int acl(const void *bytes,size_t size) const {
        if(size)return ::setxattr(reference.c_str(),"system.posix_acl_access",bytes,size,0);
        if(::removexattr(reference.c_str(),"system.posix_acl_access")<0 && errno!=ENODATA)return -1;
        return 0;
    }
};
int encodeAccessAcl(const void *bytes, size_t size, uint32_t mode, uint16_t groupRights,
                    std::vector<unsigned char> &encoded) {
    struct Header { uint32_t magic, count, flags; } header;
    if (size < sizeof(header)) return EINVAL;
    std::memcpy(&header, bytes, sizeof(header));
    if (header.count > MINE_ACL_WIRE_ENTRIES || mine_acl_wire_size(header.count) != size) return EINVAL;
    if (header.flags) return ENOTSUP;
    if (!header.count) return 0;
    constexpr uint32_t undefinedId = UINT32_MAX;
    std::vector<mine_posix_acl_entry> acl;
    acl.reserve(header.count + 4);
    acl.push_back({MINE_POSIX_ACL_OWNER, uint16_t((mode >> 6) & 7), undefinedId});
    uint16_t mask = (mode >> 3) & 7;
    acl.push_back({MINE_POSIX_ACL_GROUP_OWNER, groupRights, undefinedId});
    for (uint32_t index = 0; index < header.count; ++index) {
        mine_acl_wire_entry entry;
        std::memcpy(&entry, static_cast<const unsigned char *>(bytes) + sizeof(header) + index * sizeof(entry),
                    sizeof(entry));
        // Linux access ACLs can enforce the read, write and execute subset of
        // a local allow ACE. Applying any other ACE as a grant changes policy.
        if (entry.tag != 1 || entry.flags || (entry.permissions & ~uint32_t(14))) return ENOTSUP;
        const bool user = !std::memcmp(entry.uuid, mine_local_id_uuid_prefixes[0], 12);
        const bool group = !std::memcmp(entry.uuid, mine_local_id_uuid_prefixes[1], 12);
        if (!user && !group) return ENOTSUP;
        const auto id = uint32_t(entry.uuid[12]) << 24 | uint32_t(entry.uuid[13]) << 16 |
                        uint32_t(entry.uuid[14]) << 8 | entry.uuid[15];
        if (id == undefinedId) return EINVAL;
        const uint16_t rights = (entry.permissions & 2 ? 4 : 0) | (entry.permissions & 4 ? 2 : 0) |
                                (entry.permissions & 8 ? 1 : 0);
        mask |= rights;
        acl.push_back({uint16_t(user ? MINE_POSIX_ACL_USER : MINE_POSIX_ACL_GROUP), rights, id});
    }
    acl.push_back({MINE_POSIX_ACL_MASK, mask, undefinedId});
    acl.push_back({MINE_POSIX_ACL_OTHER, uint16_t(mode & 7), undefinedId});
    const auto key = [](const mine_posix_acl_entry &entry) { return std::pair{entry.tag, entry.id}; };
    std::sort(acl.begin(), acl.end(), [&](const auto &left, const auto &right) { return key(left) < key(right); });
    if (std::adjacent_find(acl.begin(), acl.end(), [&](const auto &left, const auto &right) {
        return key(left) == key(right);
    }) != acl.end()) return EINVAL;
    constexpr uint32_t version = MINE_POSIX_ACL_VERSION;
    encoded.resize(sizeof(version) + acl.size() * sizeof(acl.front()));
    std::memcpy(encoded.data(), &version, sizeof(version));
    std::memcpy(encoded.data() + sizeof(version), acl.data(), acl.size() * sizeof(acl.front()));
    return 0;
}
int host_file_security_read(const char *path,mine_file_security *out,void *bytes,size_t cap,unsigned nofollow) {
    if(!out || (cap&&!bytes))return fail(EINVAL);
    SecurityFile file;
    return file.open(path,nofollow)<0?-1:file.snapshot(*out,bytes,cap);
}
int host_file_security_write(const char *path,const mine_file_security *value,const void *bytes,unsigned nofollow) try {
    if(!value || (value->fields&~(MINE_SEC_OWNER|MINE_SEC_GROUP|MINE_SEC_MODE|MINE_SEC_ACL)) ||
       value->acl_size>MINE_SEC_ACL_MAX || (value->acl_size&&!bytes) ||
       ((value->fields&MINE_SEC_MODE) && value->mode>07777))return fail(EINVAL);
    SecurityFile file;
    if(file.open(path,nofollow)<0)return -1;
    bool withACL=value->fields&MINE_SEC_ACL,withMode=value->fields&MINE_SEC_MODE;
    uint32_t previous=file.status.st_mode&07777;
    std::vector<unsigned char> previousACL;
    mine_file_security saved{};
    if (withACL && !S_ISLNK(file.status.st_mode)) {
        previousACL.resize(MINE_SEC_ACL_MAX);
        if (file.snapshot(saved, previousACL.data(), previousACL.size())) return -1;
    }
    mine_file_security desired = *value;
    std::vector<unsigned char> encoded;
    uint32_t format = 0;
    if (withACL && value->acl_size >= sizeof(format)) std::memcpy(&format, bytes, sizeof(format));
    if (format == MINE_ACL_WIRE_MAGIC) {
        const uint32_t mode = withMode ? value->mode : previous;
        uint16_t groupRights = (mode >> 3) & 7;
        // With a POSIX access ACL, the stat group bits are the mask. Preserve
        // the owning group's own rights when adding a new named principal.
        for (size_t offset = sizeof(uint32_t); offset + sizeof(mine_posix_acl_entry) <= saved.acl_size;
             offset += sizeof(mine_posix_acl_entry)) {
            mine_posix_acl_entry entry;
            std::memcpy(&entry, previousACL.data() + offset, sizeof(entry));
            if (entry.tag == MINE_POSIX_ACL_GROUP_OWNER) {
                groupRights = entry.permissions & ((previous >> 3) & 7);
                break;
            }
        }
        if (int error = encodeAccessAcl(bytes, value->acl_size, mode, groupRights, encoded))
            return fail(error);
        desired.acl_size = static_cast<uint32_t>(encoded.size());
        value = &desired;
        bytes = encoded.data();
    }
    bool changeMode=withMode && previous!=value->mode;
    bool changeOwner=(value->fields&MINE_SEC_OWNER) && value->owner!=file.status.st_uid;
    bool changeGroup=(value->fields&MINE_SEC_GROUP) && value->group!=file.status.st_gid;
    if((changeOwner&&value->owner==UINT32_MAX)||(changeGroup&&value->group==UINT32_MAX))return fail(EINVAL);
    if(S_ISLNK(file.status.st_mode) && (changeMode || (withACL&&value->acl_size)))return fail(ENOTSUP);
    if(withACL && !S_ISLNK(file.status.st_mode)){
        if(!(saved.fields&MINE_SEC_ACL) && value->acl_size)return fail(ENOTSUP);
        withACL=saved.acl_size!=value->acl_size ||
            (saved.acl_size && std::memcmp(previousACL.data(),bytes,saved.acl_size));
    } else withACL=false;
    // Change the ACL before chmod so mode's group bits govern the POSIX ACL mask.
    if(withACL && file.acl(bytes,value->acl_size)<0)return fail();
    bool appliedMode=!S_ISLNK(file.status.st_mode) && withMode && (changeMode||withACL);
    int error=0;
    if(appliedMode && ::chmod(file.reference.c_str(),value->mode)<0)error=errno;
    if(!error && (changeOwner||changeGroup) && file.owner(changeOwner?value->owner:uid_t(-1),
        changeGroup?value->group:gid_t(-1))<0)error=errno;
    if(error){
        if(withACL)file.acl(previousACL.data(),saved.acl_size);
        if(appliedMode||withACL)::chmod(file.reference.c_str(),previous);
        return fail(error);
    }
    // chown may clear set-ID bits. Honor an explicit mode request after the ownership change.
    if((changeOwner||changeGroup) && withMode && (value->mode&06000) &&
       ::chmod(file.reference.c_str(),value->mode)<0)return fail();
    return 0;
} catch (const std::bad_alloc &) {
    return fail(ENOMEM);
}
