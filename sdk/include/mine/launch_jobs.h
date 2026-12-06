/* SPDX-License-Identifier: MIT -- shared per-user ServiceManagement/NSXPC catalog. */
#pragma once
#import <Foundation/Foundation.h>
#include <mine/xpc_transport.h>

BOOL mineLaunchJobSubmit(NSDictionary *job, NSError **error);
BOOL mineLaunchJobRemove(NSString *label, BOOL wait, NSError **error);
CFDictionaryRef mineLaunchJobCopyDictionary(NSString *label);
CFArrayRef mineLaunchJobCopyAllDictionaries(void);
int mineLaunchJobConnect(NSString *service, struct mine_xpc_identity *peer);
int mineLaunchJobPublish(NSString *service, const struct mine_xpc_endpoint *endpoint);
