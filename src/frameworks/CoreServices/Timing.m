/* SPDX-License-Identifier: MIT */
#import <CoreServices/CoreServices.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <time.h>

uint32_t TickCount(void) {
    struct timespec uptime;
    if (clock_gettime(CLOCK_UPTIME_RAW, &uptime)) return 0;
    return (uint32_t)((uint64_t)uptime.tv_sec * 60 + (uint64_t)uptime.tv_nsec * 60 / 1000000000);
}

static pthread_mutex_t idleLock=PTHREAD_MUTEX_INITIALIZER;
static dispatch_source_t idleTimer;
static uint32_t idleAssertion;
static uint64_t idleUntil;
static const uint64_t idleGrace=45*NSEC_PER_SEC;

static void endIdleActivity(void *context) {
    (void)context;
    pthread_mutex_lock(&idleLock);
    uint64_t now=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (idleAssertion && now>=idleUntil) {
        if (!IOPMAssertionRelease(idleAssertion)) idleAssertion=0;
        else dispatch_source_set_timer(idleTimer,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),
                                       DISPATCH_TIME_FOREVER,NSEC_PER_SEC/10);
    }
    pthread_mutex_unlock(&idleLock);
}

OSErr UpdateSystemActivity(uint8_t kind) {
    if (kind > IdleActivity) return -50;
    int32_t result=0;
    if (kind==UsrActivity) {
        uint32_t assertion=0;
        result=IOPMAssertionDeclareUserActivity(CFSTR("System Activity"),kIOPMUserActiveLocal,&assertion);
        if (!result) result=IOPMAssertionRelease(assertion);
    } else {
        pthread_mutex_lock(&idleLock);
        if (!idleTimer) {
            idleTimer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,
                                             dispatch_get_global_queue(QOS_CLASS_UTILITY,0));
            if (idleTimer) {
                dispatch_source_set_event_handler_f(idleTimer,endIdleActivity);
                dispatch_resume(idleTimer);
            }
        }
        if (!idleTimer) result=kIOReturnNoMemory;
        else {
            if (!idleAssertion) result=IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep,
                kIOPMAssertionLevelOn,CFSTR("System Activity"),&idleAssertion);
            if (!result) {
                idleUntil=clock_gettime_nsec_np(CLOCK_UPTIME_RAW)+idleGrace;
                dispatch_source_set_timer(idleTimer,dispatch_time(DISPATCH_TIME_NOW,idleGrace),
                                          DISPATCH_TIME_FOREVER,NSEC_PER_SEC/10);
            }
        }
        pthread_mutex_unlock(&idleLock);
    }
    return !result ? 0 : result == kIOReturnUnsupported ? -4 : -36;
}
