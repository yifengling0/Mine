/* SPDX-License-Identifier: MIT -- public identifier values; behavior belongs to the stream implementation. */
#pragma once
#include <CoreFoundation/CFString.h>
CF_EXTERN_C_BEGIN
extern const CFStringRef kCFStreamSSLAllowsAnyRoot, kCFStreamSSLAllowsExpiredCertificates, kCFStreamSSLAllowsExpiredRoots;
extern const CFStringRef kCFStreamSSLCertificates, kCFStreamSSLIsServer, kCFStreamSSLLevel;
extern const CFStringRef kCFStreamSSLPeerName, kCFStreamSSLValidatesCertificateChain;
extern const CFStringRef kCFStreamPropertyHTTPProxyHost, kCFStreamPropertyHTTPProxyPort;
extern const CFStringRef kCFStreamPropertyHTTPSProxyHost, kCFStreamPropertyHTTPSProxyPort;
CF_EXTERN_C_END
