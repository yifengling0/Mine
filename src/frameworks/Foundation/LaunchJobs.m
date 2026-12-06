/* SPDX-License-Identifier: MIT -- session-scoped named service activation. */
#import <mine/launch_jobs.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/loader.h>
#include <mine/app_discovery.h>
#include <servers/bootstrap.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

@interface NSTask (MineLaunchJob)
- (BOOL)mineLaunchApplicationServiceAndReturnError:(NSError **)error;
@end

typedef struct { int directory, lock; } JobCatalog;
static const size_t recordLimit = 128 * 1024;

static BOOL fail(NSError **error, int code) {
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil];
    return NO;
}

static BOOL validString(NSString *value, size_t limit) {
    if (![value isKindOfClass:NSString.class]) return NO;
    const char *utf8 = value.UTF8String;
    size_t size = utf8 ? strlen(utf8) : 0;
    return size && size < limit && size == [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

static NSString *recordName(NSString *label) {
    if (!validString(label, 240) || ![label isEqual:label.lastPathComponent] || [label hasPrefix:@"."])
        return nil;
    return [label stringByAppendingPathExtension:@"plist"];
}

static void closeCatalog(JobCatalog catalog) {
    if (catalog.lock >= 0) close(catalog.lock);
    if (catalog.directory >= 0) close(catalog.directory);
}

static int openCatalog(BOOL create, JobCatalog *catalog) {
    *catalog = (JobCatalog){-1, -1};
    NSString *root = NSProcessInfo.processInfo.environment[@"XDG_RUNTIME_DIR"];
    if (!root.isAbsolutePath) root = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
    NSString *path = [root stringByAppendingPathComponent:@"mine-launch-jobs"];
    if (create && ![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES
                                                  attributes:@{NSFilePosixPermissions:@0700} error:NULL])
        return errno ?: EIO;
    int directory = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_DIRECTORY);
    if (directory < 0) return errno;
    catalog->directory = directory;
    struct stat info;
    if (fstat(directory, &info) < 0) return errno;
    if (info.st_uid != geteuid() || (info.st_mode & 077)) return EACCES;
    catalog->lock = openat(directory, ".lock", O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK | (create ? O_CREAT : 0), 0600);
    if (catalog->lock < 0) return errno;
    if (fstat(catalog->lock, &info) < 0) return errno;
    if (!S_ISREG(info.st_mode) || info.st_uid != geteuid() || info.st_nlink != 1 || (info.st_mode & 077)) return EACCES;
    for (unsigned retry = 0; retry < 350; retry++) {
        if (flock(catalog->lock, LOCK_EX | LOCK_NB) == 0) return 0;
        if (errno != EINTR && errno != EWOULDBLOCK) return errno;
        usleep(10000);
    }
    return ETIMEDOUT;
}

static NSDictionary *readRecord(int directory, const char *name) {
    int fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return nil;
    @try {
        struct stat info;
        // Legacy run-at-load records may have been written mode 0644.
        if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_uid != geteuid() || info.st_nlink != 1 ||
            (info.st_mode & 022) || info.st_size <= 0 || info.st_size > recordLimit) return nil;
        NSMutableData *data = [NSMutableData dataWithLength:(NSUInteger)info.st_size];
        size_t offset = 0;
        while (offset < data.length) {
            ssize_t count = read(fd, (uint8_t *)data.mutableBytes + offset, data.length - offset);
            if (count < 0 && errno == EINTR) continue;
            if (count <= 0) return nil;
            offset += (size_t)count;
        }
        id value = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                            format:NULL error:NULL];
        return [value isKindOfClass:NSDictionary.class] ? value : nil;
    } @finally { close(fd); }
}

static int writeRecord(int directory, const char *name, NSDictionary *record) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:record format:NSPropertyListBinaryFormat_v1_0
                                                            options:0 error:NULL];
    if (!data) return EINVAL;
    if (data.length > recordLimit) return E2BIG;
    char temporary[40];
    snprintf(temporary, sizeof(temporary), ".job-%08x-%08x", arc4random(), arc4random());
    int fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return errno;
    int error = 0;
    size_t offset = 0;
    while (offset < data.length) {
        ssize_t count = write(fd, (const uint8_t *)data.bytes + offset, data.length - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { error = count < 0 ? errno : EIO; break; }
        offset += (size_t)count;
    }
    if (!error && fsync(fd) < 0) error = errno;
    if (close(fd) < 0 && !error) error = errno;
    if (!error && renameat(directory, temporary, directory, name) < 0) error = errno;
    if (error) unlinkat(directory, temporary, 0);
    return error;
}

static NSDictionary *findService(int directory, NSString *service, NSString **name) {
    int cursor = openat(directory, ".", O_RDONLY | O_CLOEXEC | O_DIRECTORY);
    if (cursor < 0) return nil;
    DIR *entries = fdopendir(cursor);
    if (!entries) { close(cursor); return nil; }
    NSDictionary *found = nil;
    @try {
        struct dirent *entry;
        while ((entry = readdir(entries))) {
            @autoreleasepool {
                size_t length = strlen(entry->d_name);
                if (length < 7 || strcmp(entry->d_name + length - 6, ".plist")) continue;
                NSDictionary *record = readRecord(directory, entry->d_name);
                if (![service isEqual:record[@"service"]]) continue;
                found = [record retain];
                if (name) *name = [[NSString alloc] initWithUTF8String:entry->d_name];
                break;
            }
        }
    } @finally { closedir(entries); }
    if (found && name) [*name autorelease];
    return [found autorelease];
}

static BOOL liveJob(NSDictionary *record) {
    NSNumber *pid = record[@"pid"], *start = record[@"start"];
    return [pid isKindOfClass:NSNumber.class] && [start isKindOfClass:NSNumber.class] &&
        pid.intValue > 0 && start.unsignedLongLongValue && mine_app_start_ticks(pid.intValue) == start.unsignedLongLongValue;
}

static NSDictionary *jobDictionary(NSDictionary *record, const char *filename) {
    NSDictionary *job = record[@"job"];
    if (![job isKindOfClass:NSDictionary.class]) return nil;
    NSString *name = recordName(job[@"Label"]);
    if (!name || strcmp(name.UTF8String, filename)) return nil;
    NSMutableDictionary *result = [[job mutableCopy] autorelease];
    if (liveJob(record)) result[@"PID"] = record[@"pid"];
    return result;
}

CFDictionaryRef mineLaunchJobCopyDictionary(NSString *label) {
    NSString *name = recordName(label);
    if (!name) return NULL;
    JobCatalog catalog;
    int status = openCatalog(NO, &catalog);
    @try {
        if (status) return NULL;
        const char *filename = name.UTF8String;
        return (CFDictionaryRef)[jobDictionary(readRecord(catalog.directory, filename), filename) copy];
    } @finally { closeCatalog(catalog); }
}

CFArrayRef mineLaunchJobCopyAllDictionaries(void) {
    JobCatalog catalog;
    int status = openCatalog(NO, &catalog);
    @try {
        if (status == ENOENT) return (CFArrayRef)[[NSArray alloc] init];
        if (status) return NULL;
        int cursor = openat(catalog.directory, ".", O_RDONLY | O_CLOEXEC | O_DIRECTORY);
        if (cursor < 0) return NULL;
        DIR *entries = fdopendir(cursor);
        if (!entries) {
            close(cursor);
            return NULL;
        }
        @try {
            NSMutableArray *jobs = [NSMutableArray array];
            for (;;) {
                errno = 0;
                struct dirent *entry = readdir(entries);
                if (!entry) return errno ? NULL : (CFArrayRef)[jobs copy];
                @autoreleasepool {
                    size_t length = strlen(entry->d_name);
                    if (length < 7 || strcmp(entry->d_name + length - 6, ".plist")) continue;
                    NSDictionary *job = jobDictionary(readRecord(catalog.directory, entry->d_name), entry->d_name);
                    if (job) [jobs addObject:[[job copy] autorelease]];
                }
            }
        } @finally { closedir(entries); }
    } @finally { closeCatalog(catalog); }
}

static BOOL trustedProgram(NSString *path) {
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info) || !S_ISREG(info.st_mode) ||
        (info.st_uid != geteuid() && info.st_uid != 0) || (info.st_mode & (S_ISUID | S_ISGID | 022))) return NO;
    while (![path isEqual:@"/"]) {
        path = path.stringByDeletingLastPathComponent;
        if (!path.length || lstat(path.fileSystemRepresentation, &info) || !S_ISDIR(info.st_mode) ||
            (info.st_uid != geteuid() && info.st_uid != 0) || ((info.st_mode & 022) && !(info.st_mode & S_ISVTX))) return NO;
    }
    return YES;
}

static BOOL isGuestProgram(NSString *path) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return NO;
    uint32_t magic = 0;
    ssize_t count;
    do count = read(fd, &magic, sizeof(magic)); while (count < 0 && errno == EINTR);
    close(fd);
    if (count != sizeof(magic)) return NO;
    switch (magic) {
    case MH_MAGIC_64: case 0xcafebabe: case 0xbebafeca: case 0xcafebabf: case 0xbfbafeca: return YES;
    default: return NO;
    }
}

static NSString *validateJob(NSDictionary *job, BOOL demand, NSDictionary **environment, NSError **error) {
    NSArray *keys = @[@"Label", @"Program", @"ProgramArguments", @"RunAtLoad", @"KeepAlive", @"Disabled",
                       @"WorkingDirectory", @"EnvironmentVariables", @"ProcessType", @"EnableTransactions", @"MachServices"];
    for (id key in job) if (![keys containsObject:key]) { fail(error, ENOTSUP); return nil; }
    if ((job[@"KeepAlive"] && ![job[@"KeepAlive"] isKindOfClass:NSNumber.class]) ||
        (job[@"RunAtLoad"] && ![job[@"RunAtLoad"] isKindOfClass:NSNumber.class]) ||
        (job[@"Disabled"] && ![job[@"Disabled"] isKindOfClass:NSNumber.class])) {
        fail(error, EINVAL); return nil;
    }
    if ([job[@"KeepAlive"] boolValue] || [job[@"Disabled"] boolValue] || [job[@"RunAtLoad"] boolValue] == demand ||
        (demand && (job[@"ProcessType"] || job[@"EnableTransactions"]))) { fail(error, ENOTSUP); return nil; }
    NSArray *arguments = job[@"ProgramArguments"];
    if (arguments && ![arguments isKindOfClass:NSArray.class]) { fail(error, EINVAL); return nil; }
    for (id value in arguments) if (![value isKindOfClass:NSString.class]) { fail(error, EINVAL); return nil; }
    NSString *program = job[@"Program"] ?: arguments.firstObject;
    NSString *working = job[@"WorkingDirectory"];
    NSDictionary *overrides = job[@"EnvironmentVariables"];
    if (!validString(program, PATH_MAX) || !program.isAbsolutePath ||
        (working && (!validString(working, PATH_MAX) || !working.isAbsolutePath)) ||
        (overrides && ![overrides isKindOfClass:NSDictionary.class])) { fail(error, EINVAL); return nil; }

    NSDictionary *processEnvironment = NSProcessInfo.processInfo.environment;
    NSMutableDictionary *env = [NSMutableDictionary dictionary];
    if (demand) {
        // Preserve the submitter's session context without persisting unrelated
        // inherited secrets or inheriting a future client's environment.
        for (NSString *key in @[@"HOME", @"USER", @"LOGNAME", @"PATH", @"LANG", @"LC_ALL",
                                @"XDG_RUNTIME_DIR", @"XDG_CONFIG_HOME", @"XDG_DATA_HOME", @"XDG_STATE_HOME"])
            if (processEnvironment[key]) env[key] = processEnvironment[key];
    } else {
        [env addEntriesFromDictionary:processEnvironment];
    }
    for (id key in overrides) {
        id value = overrides[key];
        if (!validString(key, 1024) || [key rangeOfString:@"="].location != NSNotFound ||
            ![value isKindOfClass:NSString.class] ||
            (demand && ([key isEqual:@"XDG_RUNTIME_DIR"] || [key hasPrefix:@"MINE_NSXPC_JOB_"]))) {
            fail(error, EINVAL); return nil;
        }
        env[key] = value;
    }
    if (demand) {
        char resolved[PATH_MAX];
        if (!realpath(program.fileSystemRepresentation, resolved)) { fail(error, errno); return nil; }
        program = [NSString stringWithUTF8String:resolved];
        if (!trustedProgram(program)) { fail(error, EACCES); return nil; }
        if (!isGuestProgram(program)) { fail(error, ENOTSUP); return nil; }
    }
    *environment = env;
    return program;
}

static NSTask *launchJob(NSDictionary *job, NSString *program, NSDictionary *environment, BOOL demand, NSError **error) {
    NSArray *arguments = job[@"ProgramArguments"];
    NSTask *task = [[[NSTask alloc] init] autorelease];
    task.launchPath = program;
    task.arguments = arguments.count > 1 ? [arguments subarrayWithRange:NSMakeRange(1, arguments.count - 1)] : @[];
    task.environment = environment;
    if (job[@"WorkingDirectory"]) task.currentDirectoryPath = job[@"WorkingDirectory"];
    if (demand) {
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        if (![task mineLaunchApplicationServiceAndReturnError:error]) return nil;
    } else if (![task launchAndReturnError:error]) {
        return nil;
    }
    return task;
}

BOOL mineLaunchJobSubmit(NSDictionary *job, NSError **error) {
    if (![job isKindOfClass:NSDictionary.class]) return fail(error, EINVAL);
    NSString *name = recordName(job[@"Label"]);
    if (!name) return fail(error, EINVAL);
    NSDictionary *services = job[@"MachServices"];
    BOOL demand = services != nil;
    NSString *service = nil;
    if (demand) {
        if (![services isKindOfClass:NSDictionary.class] || services.count != 1) return fail(error, ENOTSUP);
        service = services.allKeys.firstObject;
        if (!validString(service, BOOTSTRAP_MAX_NAME_LEN) || ![services[service] isEqual:@YES]) return fail(error, EINVAL);
    }
    NSDictionary *environment = nil;
    NSString *program = validateJob(job, demand, &environment, error);
    if (!program) return NO;
    JobCatalog catalog;
    int status = openCatalog(YES, &catalog);
    @try {
        if (status) return fail(error, status);
        NSDictionary *previous = readRecord(catalog.directory, name.UTF8String);
        if (previous[@"service"] || liveJob(previous)) return fail(error, EEXIST);
        if (demand) {
            struct mine_xpc_endpoint existing;
            if (findService(catalog.directory, service, NULL) || !mine_xpc_resolve(service.UTF8String, &existing))
                return fail(error, EEXIST);
            NSMutableDictionary *launchEnvironment = [NSMutableDictionary dictionaryWithDictionary:environment];
            launchEnvironment[@"MINE_NSXPC_JOB_LABEL"] = job[@"Label"];
            launchEnvironment[@"MINE_NSXPC_JOB_SERVICE"] = service;
            status = writeRecord(catalog.directory, name.UTF8String,
                @{@"job":job, @"service":service, @"program":program, @"environment":launchEnvironment});
            return status ? fail(error, status) : YES;
        }
        NSTask *task = launchJob(job, program, environment, NO, error);
        if (!task) return NO;
        status = writeRecord(catalog.directory, name.UTF8String,
            @{@"job":job, @"pid":@(task.processIdentifier), @"start":@(mine_app_start_ticks(task.processIdentifier))});
        if (!status) return YES;
        if (task.running) [task terminate];
        return fail(error, status);
    } @finally { closeCatalog(catalog); }
}

BOOL mineLaunchJobRemove(NSString *label, BOOL wait, NSError **error) {
    NSString *name = recordName(label);
    if (!name) return fail(error, EINVAL);
    JobCatalog catalog;
    int status = openCatalog(NO, &catalog);
    @try {
        if (status) return fail(error, status);
        NSDictionary *record = readRecord(catalog.directory, name.UTF8String);
        if (!record) return fail(error, ENOENT);
        if (liveJob(record)) {
            status = mine_app_terminate([record[@"pid"] intValue], [record[@"start"] unsignedLongLongValue], wait);
            if (status && status != ESRCH) return fail(error, status);
        }
        if (unlinkat(catalog.directory, name.UTF8String, 0) && errno != ENOENT) return fail(error, errno);
        return YES;
    } @finally { closeCatalog(catalog); }
}

static int connectPeer(NSString *service, int pid, struct mine_xpc_identity *peer) {
    struct mine_xpc_endpoint endpoint;
    if (mine_xpc_resolve(service.UTF8String, &endpoint) < 0) return -1;
    int fd = mine_xpc_connect(&endpoint);
    if (fd < 0) return -1;
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0 || mine_xpc_peer_identity(fd, peer) < 0 ||
        peer->uid != geteuid() || (pid > 0 && peer->pid != pid)) { close(fd); return -1; }
    return fd;
}

int mineLaunchJobPublish(NSString *service, const struct mine_xpc_endpoint *endpoint) {
    const char *expected = getenv("MINE_NSXPC_JOB_SERVICE");
    NSString *name = nil;
    if (expected) {
        const char *label = getenv("MINE_NSXPC_JOB_LABEL");
        if (label) name = recordName([NSString stringWithUTF8String:label]);
        if (!name || ![service isEqual:[NSString stringWithUTF8String:expected]]) return -1;
    }
    JobCatalog catalog;
    int status = openCatalog(!expected, &catalog);
    @try {
        if (status == ETIMEDOUT || (status && expected)) return -1;
        if (!status && expected) {
            NSDictionary *record = readRecord(catalog.directory, name.UTF8String);
            // A child whose activator died before committing its PID cannot
            // leave a published name or block later activation.
            if (![service isEqual:record[@"service"]] || [record[@"pid"] intValue] != getpid() || !liveJob(record)) return -1;
        } else if (!status && findService(catalog.directory, service, NULL)) {
            return -1;
        }
        // Serialize publication with submission so a manual listener cannot
        // acquire an already reserved service name.
        return mine_xpc_publish(service.UTF8String, endpoint);
    } @finally { closeCatalog(catalog); }
}

int mineLaunchJobConnect(NSString *service, struct mine_xpc_identity *peer) {
    JobCatalog catalog;
    int status = openCatalog(NO, &catalog);
    NSString *name = nil;
    NSDictionary *record = nil;
    NSTask *started = nil;
    int pid = 0;
    uint64_t ticks = 0;
    @try {
        if (status == ETIMEDOUT) return -1;
        if (status) return connectPeer(service, 0, peer);
        record = findService(catalog.directory, service, &name);
        if (!record) return connectPeer(service, 0, peer);
        if (liveJob(record)) {
            pid = [record[@"pid"] intValue];
            ticks = [record[@"start"] unsignedLongLongValue];
        } else {
            NSString *program = record[@"program"];
            NSDictionary *job = record[@"job"], *environment = record[@"environment"];
            if (!validString(program, PATH_MAX) || !program.isAbsolutePath || !trustedProgram(program) || !isGuestProgram(program) ||
                ![job isKindOfClass:NSDictionary.class] || ![environment isKindOfClass:NSDictionary.class]) return -1;
            started = launchJob(job, program, environment, YES, NULL);
            if (!started) return -1;
            pid = started.processIdentifier;
            ticks = mine_app_start_ticks(pid);
            NSMutableDictionary *active = [NSMutableDictionary dictionaryWithDictionary:record];
            active[@"pid"] = @(pid);
            active[@"start"] = @(ticks);
            if (!ticks || writeRecord(catalog.directory, name.UTF8String, active)) {
                if (started.running) [started terminate];
                return -1;
            }
        }
    } @finally { closeCatalog(catalog); }

    // The helper can publish using the independent NSXPC registry. Never
    // hold the job catalog across the client's bounded readiness wait.
    for (unsigned retry = 0; retry < 300; retry++) {
        if (mine_app_start_ticks(pid) != ticks) break;
        int fd = connectPeer(service, pid, peer);
        if (fd >= 0) {
            if (mine_app_start_ticks(pid) == ticks) return fd;
            close(fd);
            break;
        }
        usleep(10000);
    }
    if (started.running) [started terminate];
    return -1;
}
