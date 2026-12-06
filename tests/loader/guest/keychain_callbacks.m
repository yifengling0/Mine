/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Security/SecKeychain.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "keychain callbacks line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static const char password[] = "fixture password";

typedef struct {
    SecKeychainRef keychain;
    pthread_t thread;
    SecKeychainEvent events[3];
    unsigned count;
    BOOL invalid;
} Events;

static OSStatus recordEvent(SecKeychainEvent event, SecKeychainCallbackInfo *info,
                            void *context) {
    Events *state = context;
    if (state->count >= 3 || !pthread_equal(pthread_self(), state->thread) ||
        info->version != 0 || info->item || info->keychain != state->keychain ||
        info->pid != getpid()) {
        state->invalid = YES;
        return errSecParam;
    }
    state->events[state->count++] = event;
    return 0;
}

static void *changeLockState(void *context) {
    @autoreleasepool {
        SecKeychainRef keychain = context;
        if (SecKeychainLock(keychain) || SecKeychainLock(keychain) ||
            SecKeychainUnlock(keychain, 5, "wrong", true) != errSecAuthFailed ||
            SecKeychainUnlock(keychain, sizeof(password), password, true))
            return (void *)1;
        return NULL;
    }
}

static void pump(void) {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, false);
}

static int verify(SecKeychainRef keychain) {
    Events first = {.keychain = keychain, .thread = pthread_self()};
    const SecKeychainEventMask mask = kSecLockEventMask | kSecUnlockEventMask;
    CHECK(SecKeychainRemoveCallback(recordEvent) == errSecInvalidCallback);
    CHECK(!SecKeychainAddCallback(recordEvent, mask, &first));
    CHECK(SecKeychainAddCallback(recordEvent, mask, &first) == errSecDuplicateCallback);
    pump();
    pthread_t worker;
    void *result;
    CHECK(!pthread_create(&worker, NULL, changeLockState, (void *)keychain));
    CHECK(!pthread_join(worker, &result) && !result);
    CHECK(first.count == 0 && !first.invalid);
    pump();
    CHECK(first.count == 2 && !first.invalid);
    CHECK(first.events[0] == kSecLockEvent && first.events[1] == kSecUnlockEvent);

    CHECK(!SecKeychainLock(keychain));
    CHECK(!SecKeychainRemoveCallback(recordEvent));
    Events second = {.keychain = keychain, .thread = pthread_self()};
    CHECK(!SecKeychainAddCallback(recordEvent, kSecUnlockEventMask, &second));
    pump();
    CHECK(first.count == 2 && second.count == 0);
    CHECK(!SecKeychainUnlock(keychain, sizeof(password), password, true));
    CHECK(!SecKeychainLock(keychain));
    pump();
    CHECK(second.count == 1 && !second.invalid && second.events[0] == kSecUnlockEvent);
    CHECK(!SecKeychainRemoveCallback(recordEvent));
    return 0;
}

int main(void) {
    @autoreleasepool {
        char directory[] = "/tmp/mine-keychain-callbacks-XXXXXX";
        CHECK(mkdtemp(directory));
        char path[sizeof(directory) + sizeof("/probe.keychain")];
        snprintf(path, sizeof(path), "%s/probe.keychain", directory);
        SecKeychainRef keychain = NULL;
        OSStatus status = SecKeychainCreate(path, sizeof(password), password, false,
                                             NULL, &keychain);
        int failure = status || !keychain || verify(keychain);
        if (keychain) {
            failure |= SecKeychainDelete(keychain) != 0;
            CFRelease(keychain);
        }
        failure |= rmdir(directory) != 0;
        CHECK(!failure);
        puts("keychain callbacks: registration run loop, ordering, masks and removal");
        return 0;
    }
}
