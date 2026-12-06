/* SPDX-License-Identifier: MIT -- AddressBook C/ObjC compatibility layer. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>

const CFStringRef kABAddressCityKey = CFSTR("City");
const CFStringRef kABAddressCountryKey = CFSTR("Country");
const CFStringRef kABAddressHomeLabel = CFSTR("_$!<Home>!$_");
const CFStringRef kABAddressProperty = CFSTR("Address");
const CFStringRef kABAddressStateKey = CFSTR("State");
const CFStringRef kABAddressStreetKey = CFSTR("Street");
const CFStringRef kABAddressWorkLabel = CFSTR("_$!<Work>!$_");
const CFStringRef kABAddressZIPKey = CFSTR("ZIP");
const CFStringRef kABAnniversaryLabel = CFSTR("_$!<Anniversary>!$_");
const CFStringRef kABBirthdayProperty = CFSTR("Birthday");
const CFStringRef kABEmailHomeLabel = CFSTR("_$!<Home>!$_");
const CFStringRef kABEmailProperty = CFSTR("Email");
const CFStringRef kABEmailWorkLabel = CFSTR("_$!<Work>!$_");
const CFStringRef kABFirstNameProperty = CFSTR("First");
const CFStringRef kABGroupNameProperty = CFSTR("GroupName");
const CFStringRef kABHomePageLabel = CFSTR("_$!<HomePage>!$_");
const CFStringRef kABJobTitleProperty = CFSTR("JobTitle");
const CFStringRef kABLastNameProperty = CFSTR("Last");
const CFStringRef kABMaidenNameProperty = CFSTR("MaidenName");
const CFStringRef kABMiddleNameProperty = CFSTR("Middle");
const CFStringRef kABNicknameProperty = CFSTR("Nickname");
const CFStringRef kABNoteProperty = CFSTR("Note");
const CFStringRef kABOrganizationProperty = CFSTR("Organization");
const CFStringRef kABOtherDatesProperty = CFSTR("ABOtherDates");
const CFStringRef kABPersonFlags = CFSTR("ABPersonFlags");
const CFStringRef kABPhoneHomeFAXLabel = CFSTR("_$!<HomeFAX>!$_");
const CFStringRef kABPhoneHomeLabel = CFSTR("_$!<Home>!$_");
const CFStringRef kABPhoneMainLabel = CFSTR("_$!<Main>!$_");
const CFStringRef kABPhoneMobileLabel = CFSTR("_$!<Mobile>!$_");
const CFStringRef kABPhonePagerLabel = CFSTR("_$!<Pager>!$_");
const CFStringRef kABPhoneProperty = CFSTR("Phone");
const CFStringRef kABPhoneWorkFAXLabel = CFSTR("_$!<WorkFAX>!$_");
const CFStringRef kABPhoneWorkLabel = CFSTR("_$!<Work>!$_");
const CFStringRef kABRelatedNamesProperty = CFSTR("ABRelatedNames");
const CFStringRef kABSpouseLabel = CFSTR("_$!<Spouse>!$_");
const CFStringRef kABSuffixProperty = CFSTR("Suffix");
const CFStringRef kABTitleProperty = CFSTR("Title");
const CFStringRef kABUIDProperty = CFSTR("UID");
const CFStringRef kABURLsProperty = CFSTR("URLs");

@interface ABRecord : NSObject {
@public
    NSMutableDictionary *_values;
    NSString *_uid;
}
- (id)valueForProperty:(NSString *)property;
- (BOOL)setValue:(id)value forProperty:(NSString *)property;
- (NSString *)uniqueId;
@end

@implementation ABRecord
- (instancetype)init {
    if ((self = [super init])) {
        _values = [[NSMutableDictionary alloc] init];
        _uid = [[[NSUUID UUID] UUIDString] retain];
    }
    return self;
}
- (void)dealloc {
    [_values release];
    [_uid release];
    [super dealloc];
}
- (id)valueForProperty:(NSString *)property {
    if (!property) return nil;
    if ([property isEqualToString:(NSString *)kABUIDProperty]) return _uid;
    return _values[property];
}
- (BOOL)setValue:(id)value forProperty:(NSString *)property {
    if (!property) return NO;
    if (value) _values[property] = value;
    else [_values removeObjectForKey:property];
    return YES;
}
- (NSString *)uniqueId { return _uid; }
@end

@interface ABPerson : ABRecord
@end

@implementation ABPerson
@end

@interface ABAddressBook : NSObject
+ (ABAddressBook *)sharedAddressBook;
- (ABPerson *)me;
- (NSArray *)people;
- (NSArray *)groups;
- (ABRecord *)recordForUniqueId:(NSString *)uniqueId;
- (NSAttributedString *)formattedAddressFromDictionary:(NSDictionary *)address;
@end

@implementation ABAddressBook
+ (ABAddressBook *)sharedAddressBook {
    static ABAddressBook *shared = nil;
    @synchronized(self) {
        if (!shared) shared = [[self alloc] init];
    }
    return shared;
}
- (ABPerson *)me { return nil; }
- (NSArray *)people { return @[]; }
- (NSArray *)groups { return @[]; }
- (ABRecord *)recordForUniqueId:(NSString *)uniqueId { (void)uniqueId; return nil; }
- (NSAttributedString *)formattedAddressFromDictionary:(NSDictionary *)address {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *k in @[(NSString *)kABAddressStreetKey, (NSString *)kABAddressCityKey,
                          (NSString *)kABAddressStateKey, (NSString *)kABAddressZIPKey,
                          (NSString *)kABAddressCountryKey]) {
        id v = address[k];
        if ([v isKindOfClass:NSString.class] && [v length]) [parts addObject:v];
    }
    return [[[NSAttributedString alloc] initWithString:[parts componentsJoinedByString:@", "]] autorelease];
}
@end

void *ABGetSharedAddressBook(void) { return [ABAddressBook sharedAddressBook]; }
void *ABGetMe(void *ab) { return ab ? [(ABAddressBook *)ab me] : NULL; }
CFArrayRef ABCopyArrayOfAllPeople(void *ab) {
    (void)ab;
    return (CFArrayRef)[[NSArray alloc] init];
}
CFArrayRef ABCopyArrayOfAllGroups(void *ab) {
    (void)ab;
    return (CFArrayRef)[[NSArray alloc] init];
}
void *ABCopyRecordForUniqueId(void *ab, CFStringRef uniqueId) {
    (void)ab; (void)uniqueId;
    return NULL;
}
CFTypeRef ABRecordCopyValue(void *record, CFStringRef property) {
    if (!record || !property) return NULL;
    id val = [(ABRecord *)record valueForProperty:(NSString *)property];
    return val ? (CFTypeRef)[val copy] : NULL;
}
CFArrayRef ABGroupCopyArrayOfAllMembers(void *group) {
    (void)group;
    return (CFArrayRef)[[NSArray alloc] init];
}
CFArrayRef ABGroupCopyArrayOfAllSubgroups(void *group) {
    (void)group;
    return (CFArrayRef)[[NSArray alloc] init];
}
CFIndex ABMultiValueCount(void *mv) { (void)mv; return 0; }
CFTypeRef ABMultiValueCopyValueAtIndex(void *mv, CFIndex index) { (void)mv; (void)index; return NULL; }
CFStringRef ABMultiValueCopyLabelAtIndex(void *mv, CFIndex index) { (void)mv; (void)index; return NULL; }
CFStringRef ABMultiValueCopyPrimaryIdentifier(void *mv) { (void)mv; return NULL; }
CFIndex ABMultiValueIndexForIdentifier(void *mv, CFStringRef identifier) { (void)mv; (void)identifier; return -1; }
CFAttributedStringRef ABCreateFormattedAddressFromDictionary(void *ab, CFDictionaryRef address) {
    ABAddressBook *book = ab ? (ABAddressBook *)ab : [ABAddressBook sharedAddressBook];
    NSAttributedString *s = [book formattedAddressFromDictionary:(NSDictionary *)address];
    return s ? (CFAttributedStringRef)[s retain] : NULL;
}
