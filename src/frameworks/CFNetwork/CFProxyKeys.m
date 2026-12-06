/* SPDX-License-Identifier: MIT -- existing Mine own proxy identifier objects; no PAC stub. */
#import <CFNetwork/CFProxySupport.h>
#import <CFNetwork/CFSocketStream.h>
#import <Foundation/NSString.h>
const CFStringRef kCFProxyHostNameKey=(CFStringRef)@"kCFProxyHostNameKey";
const CFStringRef kCFProxyPasswordKey=(CFStringRef)@"kCFProxyPasswordKey";
const CFStringRef kCFProxyPortNumberKey=(CFStringRef)@"kCFProxyPortNumberKey";
const CFStringRef kCFProxyTypeFTP=(CFStringRef)@"kCFProxyTypeFTP";
const CFStringRef kCFProxyTypeHTTP=(CFStringRef)@"kCFProxyTypeHTTP";
const CFStringRef kCFProxyTypeHTTPS=(CFStringRef)@"kCFProxyTypeHTTPS";
const CFStringRef kCFProxyTypeKey=(CFStringRef)@"kCFProxyTypeKey";
const CFStringRef kCFProxyTypeNone=(CFStringRef)@"kCFProxyTypeNone";
const CFStringRef kCFProxyTypeSOCKS=(CFStringRef)@"kCFProxyTypeSOCKS";
const CFStringRef kCFProxyTypeAutoConfigurationURL=(CFStringRef)@"kCFProxyTypeAutoConfigurationURL";
const CFStringRef kCFProxyTypeAutoConfigurationJavaScript=(CFStringRef)@"kCFProxyTypeAutoConfigurationJavaScript";
const CFStringRef kCFProxyAutoConfigurationURLKey=(CFStringRef)@"kCFProxyAutoConfigurationURLKey";
const CFStringRef kCFProxyAutoConfigurationJavaScriptKey=(CFStringRef)@"kCFProxyAutoConfigurationJavaScriptKey";
const CFStringRef kCFProxyUsernameKey=(CFStringRef)@"kCFProxyUsernameKey";
const CFStringRef kCFStreamSSLAllowsAnyRoot=(CFStringRef)@"kCFStreamSSLAllowsAnyRoot";
const CFStringRef kCFStreamSSLAllowsExpiredCertificates=(CFStringRef)@"kCFStreamSSLAllowsExpiredCertificates";
const CFStringRef kCFStreamSSLAllowsExpiredRoots=(CFStringRef)@"kCFStreamSSLAllowsExpiredRoots";
const CFStringRef kCFStreamSSLCertificates=(CFStringRef)@"kCFStreamSSLCertificates";
const CFStringRef kCFStreamSSLIsServer=(CFStringRef)@"kCFStreamSSLIsServer";
const CFStringRef kCFStreamSSLLevel=(CFStringRef)@"kCFStreamSSLLevel";
const CFStringRef kCFStreamSSLPeerName=(CFStringRef)@"kCFStreamSSLPeerName";
const CFStringRef kCFStreamSSLValidatesCertificateChain=(CFStringRef)@"kCFStreamSSLValidatesCertificateChain";
const CFStringRef kCFStreamPropertyHTTPProxyHost=CFSTR("kCFStreamPropertyHTTPProxyHost");
const CFStringRef kCFStreamPropertyHTTPProxyPort=CFSTR("kCFStreamPropertyHTTPProxyPort");
const CFStringRef kCFStreamPropertyHTTPSProxyHost=CFSTR("kCFStreamPropertyHTTPSProxyHost");
const CFStringRef kCFStreamPropertyHTTPSProxyPort=CFSTR("kCFStreamPropertyHTTPSProxyPort");
