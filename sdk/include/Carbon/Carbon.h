/* SPDX-License-Identifier: MIT */
#pragma once
#include <Carbon/HITheme.h>
#include <CoreServices/CoreServices.h>
#include <Carbon/Pasteboard.h>
#include <ApplicationServices/Icons.h>
typedef const struct __TISInputSource *TISInputSourceRef;
typedef struct OpaqueEventRef *EventRef;
typedef struct OpaqueEventTargetRef *EventTargetRef;
typedef struct OpaqueEventHandlerRef *EventHandlerRef;
typedef struct OpaqueEventHandlerCallRef *EventHandlerCallRef;
typedef struct OpaqueEventHotKeyRef *EventHotKeyRef;
typedef struct { OSType eventClass; uint32_t eventKind; } EventTypeSpec;
typedef struct { OSType signature; uint32_t id; } EventHotKeyID;
typedef OSStatus (*EventHandlerUPP)(EventHandlerCallRef, EventRef, void *);
typedef double EventTime;
typedef uint32_t EventAttributes, EventParamName, EventParamType;
enum {
    kEventClassKeyboard = 'keyb',
    kEventRawKeyDown = 1, kEventRawKeyRepeat = 2,
    kEventRawKeyUp = 3, kEventRawKeyModifiersChanged = 4,
    kEventHotKeyPressed = 5, kEventHotKeyReleased = 6,
    kEventParamDirectObject = '----', typeEventHotKeyID = 'hkid',
    kEventParamKeyCode = 'kcod', kEventParamKeyModifiers = 'kmod',
    kEventParamKeyboardType = 'kbdt', kEventParamKeyUnicodes = 'kuni',
    kEventParamKeyMacCharCodes = 'kchr',
    kEventAttributeNone = 0, kEventAttributeUserEvent = 1,
    eventParameterNotFoundErr = -9870, eventNotHandledErr = -9874,
};
#define kHISymbolicHotKeyCode CFSTR("kHISymbolicHotKeyCode")
#define kHISymbolicHotKeyModifiers CFSTR("kHISymbolicHotKeyModifiers")
#define kHISymbolicHotKeyEnabled CFSTR("kHISymbolicHotKeyEnabled")
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kTISNotifySelectedKeyboardInputSourceChanged;
extern CFStringRef const kTISPropertyInputSourceIsASCIICapable,kTISPropertyInputSourceType,
 kTISPropertyLocalizedName,kTISPropertyUnicodeKeyLayoutData,kTISTypeKeyboardInputMode,kTISTypeKeyboardLayout;
extern CFStringRef const kTISPropertyInputSourceLanguages, kTISPropertyBundleID,
 kTISPropertyKeyLayoutNumber, kTISPropertyInputSourceID, kTISPropertyInputSourceCategory,
 kTISPropertyInputSourceIsEnabled, kTISPropertyInputSourceIsSelected, kTISPropertyInputSourceIsSelectCapable,
 kTISCategoryKeyboardInputSource;
TISInputSourceRef TISCopyCurrentKeyboardInputSource(void);
TISInputSourceRef TISCopyCurrentKeyboardLayoutInputSource(void);
TISInputSourceRef TISCopyCurrentASCIICapableKeyboardLayoutInputSource(void);
TISInputSourceRef TISCopyInputMethodKeyboardLayoutOverride(void);
CFTypeRef TISGetInputSourceProperty(TISInputSourceRef,CFStringRef);
CFArrayRef TISCreateInputSourceList(CFDictionaryRef, Boolean);
uint8_t LMGetKbdType(void);
uint8_t LMGetKbdLast(void);
OSStatus CreateEvent(CFAllocatorRef, OSType, uint32_t, EventTime, EventAttributes, EventRef *);
EventRef RetainEvent(EventRef);
void ReleaseEvent(EventRef);
OSType GetEventClass(EventRef);
uint32_t GetEventKind(EventRef);
EventTime GetEventTime(EventRef);
uint32_t GetCurrentKeyModifiers(void);
uint32_t GetCurrentEventKeyModifiers(void);
OSStatus SetEventParameter(EventRef, EventParamName, EventParamType, ByteCount, const void *);
OSStatus GetEventParameter(EventRef, EventParamName, EventParamType, EventParamType *, ByteCount,
                           ByteCount *, void *);
OSStatus RemoveEventParameter(EventRef, EventParamName);
EventTargetRef GetEventDispatcherTarget(void);
EventTargetRef GetApplicationEventTarget(void);
OSStatus InstallEventHandler(EventTargetRef, EventHandlerUPP, uint32_t, const EventTypeSpec *, void *, EventHandlerRef *);
OSStatus RemoveEventHandler(EventHandlerRef);
OSStatus SendEventToEventTarget(EventRef, EventTargetRef);
OSStatus CallNextEventHandler(EventHandlerCallRef, EventRef);
OSStatus RegisterEventHotKey(uint32_t, uint32_t, EventHotKeyID, EventTargetRef, OptionBits, EventHotKeyRef *);
OSStatus UnregisterEventHotKey(EventHotKeyRef);
OSStatus CopySymbolicHotKeys(CFArrayRef *);
enum {
    kHIHotKeyModeAllEnabled = 0,
    kHIHotKeyModeAllDisabled = 1u << 0,
    kHIHotKeyModeAllDisabledExceptUniversalAccess = 1u << 1,
};
void *PushSymbolicHotKeyMode(OptionBits options);
void PopSymbolicHotKeyMode(void *token);
OptionBits GetSymbolicHotKeyMode(void);
CFDataRef KLCreateKCAPDataForKbdType(CFAllocatorRef, int16_t keyboardType);
TISInputSourceRef TSMCurrentKeyboardInputSourceRefCreate(void);
uint32_t TSMGetDeadKeyState(void);
void TSMSetDeadKeyState(uint32_t);
OSStatus TSMKeyTranslateWithInputSource(TISInputSourceRef, uint16_t key, uint32_t modifiers,
    uint16_t action, OptionBits options, uint32_t *state, CFStringRef *result);
OSStatus TSMProcessRawKeyCode(EventRef);
#ifdef __cplusplus
}
#endif
