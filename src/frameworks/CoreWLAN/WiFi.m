// SPDX-License-Identifier: MIT
#import <CoreWLAN/CoreWLAN.h>
#include <mine/wifi_abi.h>
#include <pthread.h>
#include <stdlib.h>

_Static_assert(sizeof(mine_wifi_interface) == 44, "Wi-Fi host/guest ABI");
_Static_assert((int)kCWInterfaceModeHostAP == MINE_WIFI_MODE_AP &&
               (int)kCWPHYMode11be == MINE_WIFI_PHY_11BE, "Wi-Fi mode ABI");

@interface CWChannel () {
    NSInteger _channelNumber;
    CWChannelBand _channelBand;
}
- (instancetype)mine_initWithFrequency:(uint32_t)frequency;
@end

@implementation CWChannel
- (instancetype)mine_initWithFrequency:(uint32_t)frequency {
    self = [super init];
    if (!self)
        return nil;
    if (frequency == 2484) {
        _channelNumber = 14;
        _channelBand = kCWChannelBand2GHz;
    } else if (frequency >= 2412 && frequency <= 2472 && (frequency - 2407) % 5 == 0) {
        _channelNumber = (frequency - 2407) / 5;
        _channelBand = kCWChannelBand2GHz;
    } else if (frequency >= 4910 && frequency <= 4980 && frequency % 5 == 0) {
        _channelNumber = (frequency - 4000) / 5;
        _channelBand = kCWChannelBand5GHz;
    } else if (frequency >= 5005 && frequency <= 5895 && frequency % 5 == 0) {
        _channelNumber = (frequency - 5000) / 5;
        _channelBand = kCWChannelBand5GHz;
    } else if (frequency == 5935) {
        _channelNumber = 2;
        _channelBand = kCWChannelBand6GHz;
    } else if (frequency >= 5955 && frequency <= 7115 && (frequency - 5950) % 5 == 0) {
        _channelNumber = (frequency - 5950) / 5;
        _channelBand = kCWChannelBand6GHz;
    } else {
        [self release];
        return nil;
    }
    return self;
}
- (NSInteger)channelNumber { return _channelNumber; }
- (CWChannelBand)channelBand { return _channelBand; }
- (CWChannelWidth)channelWidth { return kCWChannelWidth20MHz; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

@implementation CWNetwork
- (NSString *)ssid { return nil; }
- (NSData *)ssidData { return nil; }
- (NSString *)bssid { return nil; }
- (CWChannel *)wlanChannel { return nil; }
- (NSInteger)rssiValue { return 0; }
- (NSInteger)noiseMeasurement { return 0; }
- (NSString *)countryCode { return nil; }
- (NSInteger)beaconInterval { return 100; }
- (BOOL)ibss { return NO; }
- (BOOL)supportsSecurity:(CWSecurity)security { (void)security; return NO; }
- (BOOL)supportsPHYMode:(CWPHYMode)phyMode { (void)phyMode; return NO; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

@implementation CWConfiguration
- (NSOrderedSet *)networkProfiles { return [NSOrderedSet orderedSet]; }
- (BOOL)requireAdministratorForAssociation { return NO; }
- (BOOL)requireAdministratorForPower { return NO; }
- (BOOL)requireAdministratorForIBSSMode { return NO; }
- (BOOL)rememberJoinedNetworks { return YES; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
@end

@interface CWInterface () {
    NSString *_name;
}
- (instancetype)mine_initWithName:(NSString *)name;
@end

static mine_wifi_interface currentState(NSString *interfaceName) {
    mine_wifi_interface state = {0};
    const char *name = [interfaceName UTF8String];
    if (name)
        mine_host_wifi_interfaces(name, &state, 1);
    return state;
}

@implementation CWInterface
+ (instancetype)interface { return [[CWWiFiClient sharedWiFiClient] interface]; }
+ (instancetype)interfaceWithName:(NSString *)name { return [[CWWiFiClient sharedWiFiClient] interfaceWithName:name]; }
+ (NSSet<NSString *> *)interfaceNames {
    NSArray<NSString *> *names = [CWWiFiClient interfaceNames];
    return names.count ? [NSSet setWithArray:names] : [NSSet set];
}
- (instancetype)mine_initWithName:(NSString *)name {
    self = [super init];
    if (self)
        _name = [name copy];
    return self;
}
- (void)dealloc {
    [_name release];
    [super dealloc];
}
- (NSString *)interfaceName { return _name; }
- (CWInterfaceMode)interfaceMode { return (CWInterfaceMode)currentState(_name).mode; }
- (CWChannel *)wlanChannel {
    uint32_t frequency = currentState(_name).frequency_mhz;
    return frequency ? [[[CWChannel alloc] mine_initWithFrequency:frequency] autorelease] : nil;
}
- (NSInteger)rssiValue { return currentState(_name).signal_dbm; }
- (NSInteger)noiseMeasurement { return currentState(_name).noise_dbm; }
- (double)transmitRate { return currentState(_name).transmit_100kbps / 10.0; }
- (NSInteger)transmitPower { return 0; }
- (CWPHYMode)activePHYMode { return (CWPHYMode)currentState(_name).phy; }
- (BOOL)powerOn { return (currentState(_name).flags & MINE_WIFI_POWERED) != 0; }
- (BOOL)serviceActive { return [self powerOn]; }
- (NSString *)ssid { return nil; }
- (NSData *)ssidData { return nil; }
- (NSString *)bssid { return nil; }
- (NSString *)hardwareAddress { return nil; }
- (NSString *)countryCode { return nil; }
- (CWSecurity)security { return kCWSecurityUnknown; }
- (CWConfiguration *)configuration { return [[[CWConfiguration alloc] init] autorelease]; }
- (NSSet<CWNetwork *> *)cachedScanResults { return [NSSet set]; }
- (NSSet<CWChannel *> *)supportedWLANChannels {
    CWChannel *ch = [self wlanChannel];
    return ch ? [NSSet setWithObject:ch] : [NSSet set];
}
- (NSSet<CWNetwork *> *)scanForNetworksWithName:(NSString *)networkName error:(NSError **)error {
    (void)networkName;
    if (error) *error = nil;
    return [NSSet set];
}
- (NSSet<CWNetwork *> *)scanForNetworksWithSSID:(NSData *)ssid error:(NSError **)error {
    (void)ssid;
    if (error) *error = nil;
    return [NSSet set];
}
- (NSSet<CWNetwork *> *)scanForNetworksWithName:(NSString *)networkName includeHidden:(BOOL)includeHidden error:(NSError **)error {
    (void)networkName; (void)includeHidden;
    if (error) *error = nil;
    return [NSSet set];
}
- (NSSet<CWNetwork *> *)scanForNetworksWithSSID:(NSData *)ssid includeHidden:(BOOL)includeHidden error:(NSError **)error {
    (void)ssid; (void)includeHidden;
    if (error) *error = nil;
    return [NSSet set];
}
- (BOOL)setPower:(BOOL)power error:(NSError **)error {
    (void)power;
    if (error) *error = [NSError errorWithDomain:@"com.apple.corewlan.error" code:-3930 userInfo:nil];
    return NO;
}
- (void)disassociate {}
@end

static CWWiFiClient *sharedClient;
static pthread_once_t sharedClientOnce = PTHREAD_ONCE_INIT;
static void createSharedClient(void) {
    sharedClient = [CWWiFiClient new];
}

static CWInterface *makeInterface(const mine_wifi_interface *state) {
    NSString *name = [NSString stringWithUTF8String:state->name];
    return name ? [[[CWInterface alloc] mine_initWithName:name] autorelease] : nil;
}

@implementation CWWiFiClient {
    id _delegate;
}
@synthesize delegate = _delegate;
+ (instancetype)sharedWiFiClient {
    pthread_once(&sharedClientOnce, createSharedClient);
    return sharedClient;
}
+ (NSArray<NSString *> *)interfaceNames {
    return [[self sharedWiFiClient] interfaceNames];
}
- (NSArray<NSString *> *)interfaceNames {
    NSArray<CWInterface *> *list = [self interfaces];
    if (!list.count) return @[];
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:list.count];
    for (CWInterface *iface in list) {
        if (iface.interfaceName.length) [names addObject:iface.interfaceName];
    }
    return [NSArray arrayWithArray:names];
}
- (BOOL)startMonitoringEventWithType:(NSInteger)type error:(NSError **)error {
    (void)type;
    if (error) *error = nil;
    return YES;
}
- (BOOL)stopMonitoringEventWithType:(NSInteger)type error:(NSError **)error {
    (void)type;
    if (error) *error = nil;
    return YES;
}
- (BOOL)stopMonitoringAllEventsAndReturnError:(NSError **)error {
    if (error) *error = nil;
    return YES;
}
- (CWInterface *)interface {
    mine_wifi_interface state;
    return mine_host_wifi_interfaces(NULL, &state, 1) ? makeInterface(&state) : nil;
}
- (CWInterface *)interfaceWithName:(NSString *)name {
    if (!name)
        return [self interface];
    const char *utf8 = [name UTF8String];
    mine_wifi_interface state;
    return utf8 && mine_host_wifi_interfaces(utf8, &state, 1) ? makeInterface(&state) : nil;
}
- (NSArray<CWInterface *> *)interfaces {
    size_t count = mine_host_wifi_interfaces(NULL, NULL, 0);
    if (!count)
        return nil;
    mine_wifi_interface *state = calloc(count, sizeof(*state));
    if (!state)
        return nil;
    count = mine_host_wifi_interfaces(NULL, state, count);
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; ++i) {
        CWInterface *interface = makeInterface(&state[i]);
        if (interface)
            [result addObject:interface];
    }
    free(state);
    return [result count] ? [NSArray arrayWithArray:result] : nil;
}
@end
