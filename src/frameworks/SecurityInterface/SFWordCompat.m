/* SPDX-License-Identifier: MIT -- SecurityInterface Trust & ChooseIdentity panels compat. */
#import <SecurityInterface/SFCertificatePanel.h>
#import <Security/SecIdentity.h>

@interface SFCertificateTrustPanel : SFCertificatePanel {
    NSString *_informativeText;
}
+ (SFCertificateTrustPanel *)sharedCertificateTrustPanel;
- (NSInteger)runModalForTrust:(SecTrustRef)trust message:(NSString *)message;
- (void)beginSheetForWindow:(NSWindow *)docWindow modalDelegate:(id)delegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo trust:(SecTrustRef)trust message:(NSString *)message;
- (void)setInformativeText:(NSString *)informativeText;
- (NSString *)informativeText;
@end
@implementation SFCertificateTrustPanel
+ (SFCertificateTrustPanel *)sharedCertificateTrustPanel {
    static SFCertificateTrustPanel *p = nil;
    @synchronized(self) { if (!p) p = [[self alloc] init]; }
    return p;
}
- (void)dealloc { [_informativeText release]; [super dealloc]; }
- (void)setInformativeText:(NSString *)t { [_informativeText release]; _informativeText = [t copy]; }
- (NSString *)informativeText { return _informativeText; }
- (NSInteger)runModalForTrust:(SecTrustRef)trust message:(NSString *)message {
    (void)message;
    return [self runModalForTrust:trust showGroup:YES];
}
- (void)beginSheetForWindow:(NSWindow *)docWindow modalDelegate:(id)delegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo trust:(SecTrustRef)trust message:(NSString *)message {
    (void)message;
    [self beginSheetForWindow:docWindow modalDelegate:delegate didEndSelector:didEndSelector contextInfo:contextInfo trust:trust showGroup:YES];
}
@end

@interface SFChooseIdentityPanel : NSPanel {
    SecIdentityRef _identity;
    NSString *_informativeText;
    NSString *_domain;
}
+ (SFChooseIdentityPanel *)sharedChooseIdentityPanel;
- (NSInteger)runModalForIdentities:(NSArray *)identities message:(NSString *)message;
- (void)beginSheetForWindow:(NSWindow *)docWindow modalDelegate:(id)delegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo identities:(NSArray *)identities message:(NSString *)message;
- (SecIdentityRef)identity;
- (void)setInformativeText:(NSString *)informativeText;
- (NSString *)informativeText;
- (void)setDomain:(NSString *)domainString;
- (NSString *)domain;
@end
@implementation SFChooseIdentityPanel
+ (SFChooseIdentityPanel *)sharedChooseIdentityPanel {
    static SFChooseIdentityPanel *p = nil;
    @synchronized(self) { if (!p) p = [[self alloc] init]; }
    return p;
}
- (void)dealloc { [_informativeText release]; [_domain release]; [super dealloc]; }
- (NSInteger)runModalForIdentities:(NSArray *)identities message:(NSString *)message {
    (void)identities; (void)message;
    return NSModalResponseCancel;
}
- (void)beginSheetForWindow:(NSWindow *)docWindow modalDelegate:(id)delegate didEndSelector:(SEL)didEndSelector contextInfo:(void *)contextInfo identities:(NSArray *)identities message:(NSString *)message {
    (void)docWindow; (void)identities; (void)message;
    if (delegate && didEndSelector && [delegate respondsToSelector:didEndSelector]) {
        ((void(*)(id,SEL,id,NSInteger,void *))[delegate methodForSelector:didEndSelector])(delegate, didEndSelector, self, NSModalResponseCancel, contextInfo);
    }
}
- (SecIdentityRef)identity { return _identity; }
- (void)setInformativeText:(NSString *)t { [_informativeText release]; _informativeText = [t copy]; }
- (NSString *)informativeText { return _informativeText; }
- (void)setDomain:(NSString *)d { [_domain release]; _domain = [d copy]; }
- (NSString *)domain { return _domain; }
@end
