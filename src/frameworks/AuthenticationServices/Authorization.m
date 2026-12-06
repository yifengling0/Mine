/* SPDX-License-Identifier: MIT */
#import <AuthenticationServices/AuthenticationServices.h>
#include <dispatch/dispatch.h>

NSErrorDomain const ASAuthorizationErrorDomain = @"com.apple.AuthenticationServices.AuthorizationError";
ASAuthorizationOperation const ASAuthorizationOperationLogin = @"login";
ASAuthorizationOperation const ASAuthorizationOperationRefresh = @"refresh";
ASAuthorizationPublicKeyCredentialUserVerificationPreference const
    ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred = @"preferred",
    ASAuthorizationPublicKeyCredentialUserVerificationPreferenceRequired = @"required",
    ASAuthorizationPublicKeyCredentialUserVerificationPreferenceDiscouraged = @"discouraged";
ASAuthorizationPublicKeyCredentialAttestationKind const
    ASAuthorizationPublicKeyCredentialAttestationKindNone = @"none",
    ASAuthorizationPublicKeyCredentialAttestationKindDirect = @"direct",
    ASAuthorizationPublicKeyCredentialAttestationKindIndirect = @"indirect";

@interface ASAuthorizationRequest ()
- (instancetype)mineInitWithProvider:(id)provider;
@end

@implementation ASAuthorizationRequest
- (instancetype)mineInitWithProvider:(id)provider {
    if ((self = [super init]))
        _provider = [provider retain];
    return self;
}
- (void)dealloc {
    [_provider release];
    [super dealloc];
}
@end

@implementation ASAuthorization
- (void)dealloc {
    [_provider release];
    [_credential release];
    [super dealloc];
}
@end

@implementation ASAuthorizationController {
    BOOL _pending, _canceled;
}
- (instancetype)initWithAuthorizationRequests:(NSArray<ASAuthorizationRequest *> *)authorizationRequests {
    if ((self = [super init]))
        _authorizationRequests = [(authorizationRequests ?: @[]) copy];
    return self;
}
- (void)performRequests {
    [self performRequestsWithOptions:0];
}
- (void)performAutoFillAssistedRequests {
    [self performRequests];
}
- (void)performRequestsWithOptions:(ASAuthorizationControllerRequestOptions)options {
    (void)options;
    @synchronized(self) {
        if (_pending)
            return;
        _pending = YES;
        _canceled = NO;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL canceled;
        @synchronized(self) {
            canceled = _canceled;
            _pending = NO;
        }
        ASAuthorizationError code;
        NSString *message;
        if (canceled) {
            code = ASAuthorizationErrorCanceled;
            message = @"The authorization request was canceled.";
        } else if (!_authorizationRequests.count) {
            code = ASAuthorizationErrorFailed;
            message = @"No authorization requests were provided.";
        } else {
            code = ASAuthorizationErrorNotHandled;
            message = @"No system credential or single sign-on provider can handle these requests.";
        }
        id<ASAuthorizationControllerDelegate> delegate = self.delegate;
        if ([delegate respondsToSelector:@selector(authorizationController:didCompleteWithError:)]) {
            NSError *error = [NSError errorWithDomain:ASAuthorizationErrorDomain code:code
                                           userInfo:@{NSLocalizedDescriptionKey: message}];
            [delegate authorizationController:self didCompleteWithError:error];
        }
    });
}
- (void)cancel {
    @synchronized(self) {
        if (_pending)
            _canceled = YES;
    }
}
- (void)dealloc {
    [_authorizationRequests release];
    [super dealloc];
}
@end

@implementation ASAuthorizationPlatformPublicKeyCredentialDescriptor
- (instancetype)initWithCredentialID:(NSData *)credentialID {
    if ((self = [super init]))
        _credentialID = [credentialID copy];
    return self;
}
- (void)dealloc {
    [_credentialID release];
    [super dealloc];
}
@end

@interface ASAuthorizationPlatformPublicKeyCredentialAssertionRequest ()
@property(nonatomic, readwrite, copy) NSString *relyingPartyIdentifier;
@property(nonatomic, copy) NSData *clientDataHash;
@end

@implementation ASAuthorizationPlatformPublicKeyCredentialAssertionRequest
- (void)dealloc {
    [_relyingPartyIdentifier release];
    [_challenge release];
    [_userVerificationPreference release];
    [_allowedCredentials release];
    [_clientDataHash release];
    [super dealloc];
}
@end

@interface ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest ()
@property(nonatomic, readwrite, copy) NSString *relyingPartyIdentifier;
@property(nonatomic, copy) NSData *clientDataHash;
@end

@implementation ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest
- (void)dealloc {
    [_relyingPartyIdentifier release];
    [_challenge release];
    [_name release];
    [_displayName release];
    [_userID release];
    [_userVerificationPreference release];
    [_attestationPreference release];
    [_excludedCredentials release];
    [_clientDataHash release];
    [super dealloc];
}
@end

@implementation ASAuthorizationPlatformPublicKeyCredentialProvider
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)relyingPartyIdentifier {
    if ((self = [super init]))
        _relyingPartyIdentifier = [relyingPartyIdentifier copy];
    return self;
}
- (ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *)createCredentialAssertionRequestWithChallenge:(NSData *)challenge {
    ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *request =
        [[[ASAuthorizationPlatformPublicKeyCredentialAssertionRequest alloc] mineInitWithProvider:self] autorelease];
    request.relyingPartyIdentifier = self.relyingPartyIdentifier;
    request.challenge = challenge;
    request.allowedCredentials = @[];
    request.userVerificationPreference = ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred;
    return request;
}
- (ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *)createCredentialRegistrationRequestWithChallenge:(NSData *)challenge
    name:(NSString *)name userID:(NSData *)userID {
    ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *request =
        [[[ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest alloc] mineInitWithProvider:self] autorelease];
    request.relyingPartyIdentifier = self.relyingPartyIdentifier;
    request.challenge = challenge;
    request.name = request.displayName = name;
    request.userID = userID;
    request.excludedCredentials = @[];
    request.attestationPreference = ASAuthorizationPublicKeyCredentialAttestationKindNone;
    request.userVerificationPreference = ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred;
    return request;
}
- (void)dealloc {
    [_relyingPartyIdentifier release];
    [super dealloc];
}
@end

@implementation ASAuthorizationWebBrowserPublicKeyCredentialManager
+ (BOOL)isDeviceConfiguredForPasskeys { return NO; }
- (ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState)authorizationStateForPlatformCredentials {
    return ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateDenied;
}
- (void)requestAuthorizationForPublicKeyCredentials:
    (void (^)(ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState))completionHandler {
    if (completionHandler)
        dispatch_async(dispatch_get_main_queue(), ^{ completionHandler(self.authorizationStateForPlatformCredentials); });
}
- (void)platformCredentialsForRelyingParty:(NSString *)relyingParty
    completionHandler:(void (^)(NSArray<ASAuthorizationWebBrowserPlatformPublicKeyCredential *> *))completionHandler {
    (void)relyingParty;
    if (completionHandler)
        dispatch_async(dispatch_get_main_queue(), ^{ completionHandler(@[]); });
}
@end

@implementation ASAuthorizationSingleSignOnRequest
- (void)dealloc {
    [_requestedOperation release];
    [_requestedScopes release];
    [_authorizationOptions release];
    [super dealloc];
}
@end

@implementation ASAuthorizationSingleSignOnProvider
+ (instancetype)authorizationProviderWithIdentityProviderURL:(NSURL *)url {
    ASAuthorizationSingleSignOnProvider *provider = [[[self alloc] init] autorelease];
    provider->_URL = [url copy];
    return provider;
}
- (BOOL)canPerformAuthorization { return NO; }
- (ASAuthorizationSingleSignOnRequest *)createRequest {
    return [[[ASAuthorizationSingleSignOnRequest alloc] mineInitWithProvider:self] autorelease];
}
- (void)dealloc {
    [_URL release];
    [super dealloc];
}
@end
