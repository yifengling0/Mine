/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreFoundation/CoreFoundation.h>
#ifdef __cplusplus
extern "C" {
#endif
extern CFStringRef const kUTTypeApplication;
extern CFStringRef const kUTTypeBundle;
extern CFStringRef const kUTTypeData;
extern const CFStringRef kUTTypeHTML;
extern const CFStringRef kUTTypeInternetLocation;
extern const CFStringRef kUTTypeScalableVectorGraphics;
extern CFStringRef const kUTTypeItem;
extern CFStringRef const kUTTypeContent;
extern CFStringRef const kUTTypeDirectory;
extern CFStringRef const kUTTypeFolder;
extern CFStringRef const kUTTypePackage;
extern CFStringRef const kUTTypeImage;
extern CFStringRef const kUTTypeAudio;
extern CFStringRef const kUTTypeMovie;
extern CFStringRef const kUTTypeVideo;
extern CFStringRef const kUTTypeText;
extern CFStringRef const kUTTypePlainText;
extern CFStringRef const kUTTypeUTF8PlainText;
extern CFStringRef const kUTTypeUTF16PlainText;
extern CFStringRef const kUTTypePICT;
extern CFStringRef const kUTTypeXML;
extern CFStringRef const kUTTypeJPEG;
extern CFStringRef const kUTTypeJPEG2000;
extern CFStringRef const kUTTypePNG;
extern CFStringRef const kUTTypeTIFF;
extern CFStringRef const kUTTypeGIF;
extern CFStringRef const kUTTypeBMP;
extern CFStringRef const kUTTypeICO;
extern CFStringRef const kUTTypeICNS;
extern CFStringRef const kUTTypeAppleICNS;
extern CFStringRef const kUTTypeQuickTimeImage;
extern CFStringRef const kUTTypeRawImage;
extern CFStringRef const kUTTypeSVG;
extern CFStringRef const kUTTypeQuickTimeMovie;
extern CFStringRef const kUTTypeMPEG;
extern CFStringRef const kUTTypeMP3;
extern CFStringRef const kUTTypeMPEG4Audio;
extern CFStringRef const kUTTypeAIFF;
extern CFStringRef const kUTTypeWAV;
extern CFStringRef const kUTTypePDF;
extern CFStringRef const kUTTypeFileURL;
extern CFStringRef const kUTTypeResolvable;
extern CFStringRef const kUTTagClassFilenameExtension;
extern CFStringRef const kUTTagClassMIMEType;
extern CFStringRef const kUTTagClassOSType;
CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef,CFStringRef,CFStringRef);
CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef,CFStringRef,CFStringRef);
CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef,CFStringRef);
CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef,CFStringRef);
CFDictionaryRef UTTypeCopyDeclaration(CFStringRef);
CFStringRef UTTypeCopyDescription(CFStringRef);
Boolean UTTypeConformsTo(CFStringRef,CFStringRef);
Boolean UTTypeEqual(CFStringRef,CFStringRef);
Boolean UTTypeIsDeclared(CFStringRef);
Boolean UTTypeIsDynamic(CFStringRef);
CFStringRef UTCreateStringForOSType(uint32_t);
uint32_t UTGetOSTypeFromString(CFStringRef);
#ifdef __cplusplus
}
#endif
extern CFStringRef const kUTTypeVCard;
extern CFStringRef const kUTTypeInkText;
