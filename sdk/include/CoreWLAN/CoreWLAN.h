// SPDX-License-Identifier: MIT
#ifndef MINE_COREWLAN_H
#define MINE_COREWLAN_H

#import <Foundation/Foundation.h>

typedef enum CWInterfaceMode : NSInteger {
    kCWInterfaceModeNone = 0,
    kCWInterfaceModeStation = 1,
    kCWInterfaceModeIBSS = 2,
    kCWInterfaceModeHostAP = 3,
} CWInterfaceMode;

typedef enum CWPHYMode : NSInteger {
    kCWPHYModeNone = 0,
    kCWPHYMode11a = 1,
    kCWPHYMode11b = 2,
    kCWPHYMode11g = 3,
    kCWPHYMode11n = 4,
    kCWPHYMode11ac = 5,
    kCWPHYMode11ax = 6,
    kCWPHYMode11be = 7,
} CWPHYMode;

typedef enum CWChannelBand : NSInteger {
    kCWChannelBandUnknown = 0,
    kCWChannelBand2GHz = 1,
    kCWChannelBand5GHz = 2,
    kCWChannelBand6GHz = 3,
} CWChannelBand;

typedef enum CWChannelWidth : NSInteger {
    kCWChannelWidthUnknown = 0,
    kCWChannelWidth20MHz = 1,
    kCWChannelWidth40MHz = 2,
    kCWChannelWidth80MHz = 3,
    kCWChannelWidth160MHz = 4,
} CWChannelWidth;

typedef enum CWSecurity : NSInteger {
    kCWSecurityNone = 0,
    kCWSecurityWEP = 1,
    kCWSecurityWPAPersonal = 2,
    kCWSecurityWPAPersonalMixed = 3,
    kCWSecurityWPA2Personal = 4,
    kCWSecurityPersonal = 5,
    kCWSecurityDynamicWEP = 6,
    kCWSecurityWPAEnterprise = 7,
    kCWSecurityWPAEnterpriseMixed = 8,
    kCWSecurityWPA2Enterprise = 9,
    kCWSecurityEnterprise = 10,
    kCWSecurityWPA3Personal = 11,
    kCWSecurityWPA3Enterprise = 12,
    kCWSecurityWPA3Transition = 13,
    kCWSecurityUnknown = NSIntegerMax,
} CWSecurity;

@interface CWChannel : NSObject <NSCopying>
@property(readonly) NSInteger channelNumber;
@property(readonly) CWChannelBand channelBand;
@property(readonly) CWChannelWidth channelWidth;
@end

@interface CWNetwork : NSObject <NSCopying>
@property(readonly, copy) NSString *ssid;
@property(readonly, copy) NSData *ssidData;
@property(readonly, copy) NSString *bssid;
@property(readonly) CWChannel *wlanChannel;
@property(readonly) NSInteger rssiValue;
@property(readonly) NSInteger noiseMeasurement;
@property(readonly, copy) NSString *countryCode;
@property(readonly) NSInteger beaconInterval;
@property(readonly) BOOL ibss;
- (BOOL)supportsSecurity:(CWSecurity)security;
- (BOOL)supportsPHYMode:(CWPHYMode)phyMode;
@end

@interface CWConfiguration : NSObject <NSCopying>
@property(readonly, copy) NSOrderedSet *networkProfiles;
@property(readonly) BOOL requireAdministratorForAssociation;
@property(readonly) BOOL requireAdministratorForPower;
@property(readonly) BOOL requireAdministratorForIBSSMode;
@property(readonly) BOOL rememberJoinedNetworks;
@end

@interface CWInterface : NSObject
+ (instancetype)interface;
+ (instancetype)interfaceWithName:(NSString *)name;
+ (NSSet<NSString *> *)interfaceNames;
@property(readonly, copy) NSString *interfaceName;
@property(readonly) CWInterfaceMode interfaceMode;
@property(readonly) CWChannel *wlanChannel;
@property(readonly) NSInteger rssiValue;
@property(readonly) NSInteger noiseMeasurement;
@property(readonly) double transmitRate;
@property(readonly) NSInteger transmitPower;
@property(readonly) CWPHYMode activePHYMode;
@property(readonly) BOOL powerOn;
@property(readonly) BOOL serviceActive;
@property(readonly, copy) NSString *ssid;
@property(readonly, copy) NSData *ssidData;
@property(readonly, copy) NSString *bssid;
@property(readonly, copy) NSString *hardwareAddress;
@property(readonly, copy) NSString *countryCode;
@property(readonly) CWSecurity security;
@property(readonly) CWConfiguration *configuration;
@property(readonly, copy) NSSet<CWNetwork *> *cachedScanResults;
@property(readonly, copy) NSSet<CWChannel *> *supportedWLANChannels;
- (NSSet<CWNetwork *> *)scanForNetworksWithName:(NSString *)networkName error:(NSError **)error;
- (NSSet<CWNetwork *> *)scanForNetworksWithSSID:(NSData *)ssid error:(NSError **)error;
- (NSSet<CWNetwork *> *)scanForNetworksWithName:(NSString *)networkName includeHidden:(BOOL)includeHidden error:(NSError **)error;
- (NSSet<CWNetwork *> *)scanForNetworksWithSSID:(NSData *)ssid includeHidden:(BOOL)includeHidden error:(NSError **)error;
- (BOOL)setPower:(BOOL)power error:(NSError **)error;
- (void)disassociate;
@end

@interface CWWiFiClient : NSObject
+ (instancetype)sharedWiFiClient;
+ (NSArray<NSString *> *)interfaceNames;
@property(assign) id delegate;
- (CWInterface *)interface;
- (CWInterface *)interfaceWithName:(NSString *)interfaceName;
- (NSArray<CWInterface *> *)interfaces;
- (NSArray<NSString *> *)interfaceNames;
- (BOOL)startMonitoringEventWithType:(NSInteger)type error:(NSError **)error;
- (BOOL)stopMonitoringEventWithType:(NSInteger)type error:(NSError **)error;
- (BOOL)stopMonitoringAllEventsAndReturnError:(NSError **)error;
@end

#endif
