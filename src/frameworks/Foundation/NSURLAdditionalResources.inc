/* SPDX-License-Identifier: MIT -- supplementary Darwin NSURL resource properties. */
static NSString *fileType(mode_t mode) {
    switch (mode & S_IFMT) {
    case S_IFREG: return NSURLFileResourceTypeRegular;
    case S_IFDIR: return NSURLFileResourceTypeDirectory;
    case S_IFLNK: return NSURLFileResourceTypeSymbolicLink;
    case S_IFSOCK: return NSURLFileResourceTypeSocket;
    case S_IFIFO: return NSURLFileResourceTypeNamedPipe;
    case S_IFCHR: return NSURLFileResourceTypeCharacterSpecial;
    case S_IFBLK: return NSURLFileResourceTypeBlockSpecial;
    default: return NSURLFileResourceTypeUnknown;
    }
}
static NSDate *fileDate(struct timespec time) {
    return [NSDate dateWithTimeIntervalSince1970:(double)time.tv_sec + time.tv_nsec*1e-9];
}
static bool bundleDirectory(NSURL *url, mode_t mode) {
    if (!S_ISDIR(mode)) return false;
    NSString *extension=url.pathExtension.lowercaseString;
    if ([extension isEqual:@"app"] || [extension isEqual:@"framework"] || [extension isEqual:@"bundle"] ||
        [extension isEqual:@"appex"] || [extension isEqual:@"plugin"] || [extension isEqual:@"kext"]) return true;
    return [NSFileManager.defaultManager fileExistsAtPath:[url.path stringByAppendingPathComponent:@"Contents/Info.plist"]];
}
static NSString *resourceTypeProperty(NSURL *url, mode_t mode, bool description) {
    static decltype(&UTTypeCreatePreferredIdentifierForTag) preferred;
    static decltype(&UTTypeCopyDescription) describe;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        void *services=dlopen("/System/Library/Frameworks/CoreServices.framework/Versions/A/CoreServices",RTLD_LOCAL|RTLD_LAZY);
        if (services) {
            preferred=(decltype(preferred))dlsym(services,"UTTypeCreatePreferredIdentifierForTag");
            describe=(decltype(describe))dlsym(services,"UTTypeCopyDescription");
        }
    });
    NSString *identifier=nil;
    if (S_ISLNK(mode)) identifier=@"public.symlink";
    else if (S_ISDIR(mode)) identifier=bundleDirectory(url,mode) ?
        ([url.pathExtension.lowercaseString isEqual:@"app"] ? @"com.apple.application-bundle" : @"com.apple.package") : @"public.folder";
    else if (preferred && url.pathExtension.length)
        identifier=[(NSString *)preferred((CFStringRef)@"public.filename-extension",(CFStringRef)url.pathExtension,NULL) autorelease];
    if (!identifier || [identifier hasPrefix:@"dyn."]) {
        mine_workspace_info info{};
        if (preferred && !mine_workspace_file(url.fileSystemRepresentation,&info)) {
            if (info.mime) {
                NSString *mime=[NSString stringWithUTF8String:info.mime];
                NSString *inferred=[(NSString *)preferred((CFStringRef)@"public.mime-type",(CFStringRef)mime,NULL) autorelease];
                if (inferred && (![inferred hasPrefix:@"dyn."] || !identifier)) identifier=inferred;
            }
            free(info.name); free(info.mime); free(info.filesystem); free(info.volume);
        }
    }
    if (!identifier && S_ISREG(mode)) identifier=@"public.data";
    return description && identifier ? (describe ? [(NSString *)describe((CFStringRef)identifier) autorelease] : nil) : identifier;
}
static id resourceContentType(NSURL *url, mode_t mode) {
    NSString *identifier = resourceTypeProperty(url, mode, false);
    if (!identifier) return nil;
    Class type = NSClassFromString(@"UTType");
    if (!type) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            dlopen("/System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers",
                   RTLD_LOCAL | RTLD_LAZY);
        });
        type = NSClassFromString(@"UTType");
    }
    return [(id)type typeWithIdentifier:identifier];
}
static NSString *volumeUUID(const char *source) {
    if (strncmp(source,"/dev/",5)) return nil;
    struct stat actual{};
    if (stat(source,&actual) || !S_ISBLK(actual.st_mode)) return nil;
    NSString *directory=@"/dev/disk/by-uuid";
    for (NSString *idString in [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory error:nullptr]) {
        struct stat entry{};
        if (!stat([directory stringByAppendingPathComponent:idString].fileSystemRepresentation,&entry) &&
            S_ISBLK(entry.st_mode) && entry.st_rdev==actual.st_rdev) return idString;
    }
    return nil;
}
static id volumeProperty(NSString *key,const struct statfs &volume) {
    const char *fs=volume.f_fstypename;
    if ([key isEqual:NSURLVolumeURLKey]) return volume.f_mntonname[0] ?
        [NSURL fileURLWithPath:[NSString stringWithUTF8String:volume.f_mntonname] isDirectory:YES] : nil;
    if ([key isEqual:NSURLVolumeIsLocalKey]) return @((BOOL)!!(volume.f_flags&MNT_LOCAL));
    if ([key isEqual:NSURLVolumeIsReadOnlyKey]) return @((BOOL)!!(volume.f_flags&1));
    if ([key isEqual:NSURLVolumeIsAutomountedKey]) return fs[0] ? @((BOOL)!strcmp(fs,"autofs")) : nil;
    if ([key isEqual:NSURLVolumeLocalizedFormatDescriptionKey]) return fs[0] ? [NSString stringWithUTF8String:fs] : nil;
    if ([key isEqual:NSURLVolumeResourceCountKey])
        return volume.f_files && volume.f_files>=volume.f_ffree ? @(volume.f_files-volume.f_ffree) : nil;
    if ([key isEqual:NSURLVolumeCreationDateKey]) {
        struct stat mount{};
        return !stat(volume.f_mntonname,&mount) && (mount.st_birthtimespec.tv_sec || mount.st_birthtimespec.tv_nsec) ?
            fileDate(mount.st_birthtimespec) : nil;
    }
    if ([key isEqual:NSURLVolumeUUIDStringKey]) return volumeUUID(volume.f_mntfromname);
    if ([key isEqual:NSURLVolumeSupportsVolumeSizesKey]) return @((BOOL)(volume.f_bsize && volume.f_blocks));
    if ([key isEqual:NSURLVolumeSupportsFileCloningKey]) {
        if (!strcmp(fs, "btrfs") || !strcmp(fs, "bcachefs")) return @YES;
        if (!strcmp(fs, "ext2") || !strcmp(fs, "ext3") || !strcmp(fs, "ext4") ||
            !strcmp(fs, "tmpfs") || !strcmp(fs, "vfat") || !strcmp(fs, "exfat")) return @NO;
    }
    if ([key isEqual:NSURLVolumeSupportsJournalingKey]) {
        if (!strcmp(fs,"xfs") || !strcmp(fs,"ext3") || !strcmp(fs,"ext4")) return @YES;
        if (!strcmp(fs,"tmpfs") || !strcmp(fs,"ext2") || !strcmp(fs,"vfat") || !strcmp(fs,"exfat")) return @NO;
    }
    if ([key isEqual:NSURLVolumeIsJournalingKey]) {
        if (!strcmp(fs,"xfs") || !strcmp(fs,"ext3")) return @YES;
        if (!strcmp(fs,"tmpfs") || !strcmp(fs,"ext2") || !strcmp(fs,"vfat") || !strcmp(fs,"exfat")) return @NO;
    }
    bool posix=!strcmp(fs,"ext2") || !strcmp(fs,"ext3") || !strcmp(fs,"ext4") ||
               !strcmp(fs,"btrfs") || !strcmp(fs,"xfs") || !strcmp(fs,"tmpfs") || !strcmp(fs,"zfs");
    if (posix && ([key isEqual:NSURLVolumeSupportsAdvisoryFileLockingKey] ||
        [key isEqual:NSURLVolumeSupportsHardLinksKey] || [key isEqual:NSURLVolumeSupportsSymbolicLinksKey] ||
        [key isEqual:NSURLVolumeSupportsRenamingKey] || [key isEqual:NSURLVolumeSupportsCasePreservedNamesKey] ||
        [key isEqual:NSURLVolumeSupportsCaseSensitiveNamesKey] || [key isEqual:NSURLVolumeSupportsSparseFilesKey] ||
        [key isEqual:NSURLVolumeSupportsZeroRunsKey])) return @YES;
    return nil;
}
static int additionalFileResource(NSURL *url,NSString *key,const struct stat &st,struct statfs &volume,
                                  VolumeIdentity &identity,bool &haveVolume,id *out,NSError **error) {
    if ([key isEqual:NSURLAttributeModificationDateKey]) *out=fileDate(st.st_ctimespec);
    else if ([key isEqual:NSURLContentAccessDateKey]) *out=fileDate(st.st_atimespec);
    else if ([key isEqual:NSURLPathKey]) *out=url.path;
    else if ([key isEqual:NSURLFileResourceTypeKey]) *out=fileType(st.st_mode);
    else if ([key isEqual:NSURLLinkCountKey]) *out=@(st.st_nlink);
    else if ([key isEqual:NSURLPreferredIOBlockSizeKey]) *out=@(st.st_blksize);
    else if ([key isEqual:NSURLIsPackageKey]) *out=@((BOOL)bundleDirectory(url,st.st_mode));
    else if ([key isEqual:NSURLIsApplicationKey]) {
        NSBundle *bundle = S_ISDIR(st.st_mode) && [url.pathExtension.lowercaseString isEqual:@"app"] ?
            [NSBundle bundleWithURL:url] : nil;
        *out = @([[bundle objectForInfoDictionaryKey:@"CFBundlePackageType"] isEqual:@"APPL"]);
    }
    else if ([key isEqual:NSURLIsUserImmutableKey]) *out=@((BOOL)!!(st.st_flags&2));
    else if ([key isEqual:NSURLIsSystemImmutableKey]) *out=@((BOOL)!!(st.st_flags&0x20000));
    else if ([key isEqual:NSURLTypeIdentifierKey] || [key isEqual:NSURLLocalizedTypeDescriptionKey])
        *out=resourceTypeProperty(url,st.st_mode,[key isEqual:NSURLLocalizedTypeDescriptionKey]);
    else if ([key isEqual:NSURLContentTypeKey]) *out=resourceContentType(url,st.st_mode);
    else if ([key isEqual:NSURLFileIdentifierKey]) *out = @(st.st_ino);
    else if ([key isEqual:NSURLFileResourceIdentifierKey]) {
        const uint64_t idPair[]={(uint32_t)st.st_dev,st.st_ino};
        *out=[NSData dataWithBytes:idPair length:sizeof(idPair)];
    } else if ([key isEqual:NSURLFileAllocatedSizeKey] || [key isEqual:NSURLTotalFileAllocatedSizeKey]) {
        int64_t size;
        if (__builtin_mul_overflow(st.st_blocks,512,&size)) {mineFileError(error,url.path,EOVERFLOW,NO);return -1;}
        *out=@(size);
    } else if ([key isEqual:NSURLTotalFileSizeKey]) {
        long fork=mine_file_read_attribute(url.fileSystemRepresentation,"com.apple.ResourceFork",nullptr,0,1);
        if (fork<0 && errno!=ENOATTR && errno!=ENOTSUP) {mineFileError(error,url.path,errno,NO);return -1;}
        int64_t total;
        if (__builtin_add_overflow(st.st_size,fork>0?fork:0,&total)) {mineFileError(error,url.path,EOVERFLOW,NO);return -1;}
        *out=@(total);
    } else if ([key isEqual:NSURLIsExcludedFromBackupKey]) {
        long mark=mine_file_read_attribute(url.fileSystemRepresentation,"com.apple.metadata:com_apple_backup_excludeItem",nullptr,0,1);
        if (mark<0 && errno!=ENOATTR && errno!=ENOTSUP) {mineFileError(error,url.path,errno,NO);return -1;}
        *out=@((BOOL)((st.st_flags&1) || mark>=0));
    } else if ([key isEqual:NSURLLabelNumberKey] || [key isEqual:NSURLLocalizedLabelKey]) {
        NSData *info=nil;MetadataState state=finderInfo(url,&info,error);
        if (state==MetadataState::failed) return -1;
        if (state!=MetadataState::unavailable) {
            NSUInteger label=(finderFlags(info)>>1)&7;
            static NSString *const labels[]={@"None",@"Gray",@"Green",@"Purple",@"Blue",@"Yellow",@"Red",@"Orange"};
            *out=[key isEqual:NSURLLabelNumberKey] ? @(label) :
                [NSBundle.mainBundle localizedStringForKey:labels[label] value:labels[label] table:nil];
        }
    } else if ([key isEqual:NSURLIsUbiquitousItemKey]) {
        *out=@NO;
    } else if ([key isEqual:NSURLIsVolumeKey] || [key isEqual:NSURLIsMountTriggerKey] || [key hasPrefix:@"NSURLVolume"]) {
        if (!haveVolume) {
            int status=readVolume(url.fileSystemRepresentation,volume,identity);
            if (status) {mineFileError(error,url.path,status,NO);return -1;}
            haveVolume=true;
        }
        if ([key isEqual:NSURLIsVolumeKey]) {
            struct stat root{};
            if (volume.f_mntonname[0] && !stat(volume.f_mntonname,&root))
                *out=@((BOOL)(root.st_dev==st.st_dev && root.st_ino==st.st_ino));
        } else if ([key isEqual:NSURLIsMountTriggerKey]) *out=@((BOOL)!strcmp(volume.f_fstypename,"autofs"));
        else *out=volumeProperty(key,volume);
    }
    return 0;
}
