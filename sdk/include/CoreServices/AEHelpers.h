/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/AEDataModel.h>
#include <stdarg.h>

typedef struct AEBuildError { uint32_t fError, fErrorPos; } AEBuildError;
enum {
    aeBuildSyntaxNoErr=0, aeBuildSyntaxBadToken=1, aeBuildSyntaxBadEOF=2,
    aeBuildSyntaxNoEOF=3, aeBuildSyntaxBadNegative=4, aeBuildSyntaxMissingQuote=5,
    aeBuildSyntaxBadHex=6, aeBuildSyntaxOddHex=7, aeBuildSyntaxNoCloseHex=8,
    aeBuildSyntaxUncoercedHex=9, aeBuildSyntaxNoCloseString=10, aeBuildSyntaxBadDesc=11,
    aeBuildSyntaxBadData=12, aeBuildSyntaxNoCloseParen=13, aeBuildSyntaxNoCloseBracket=14,
    aeBuildSyntaxNoCloseBrace=15, aeBuildSyntaxNoKey=16, aeBuildSyntaxNoColon=17,
    aeBuildSyntaxCoercedList=18, aeBuildSyntaxUncoercedDoubleAt=19,
};

#ifdef __cplusplus
extern "C" {
#endif
int32_t AEBuildDesc(AEDesc *, AEBuildError *, const char *, ...);
int32_t vAEBuildDesc(AEDesc *, AEBuildError *, const char *, va_list);
int32_t AEBuildParameters(AEDesc *, AEBuildError *, const char *, ...);
int32_t vAEBuildParameters(AEDesc *, AEBuildError *, const char *, va_list);
int32_t AEBuildAppleEvent(uint32_t, uint32_t, DescType, const void *, Size, int16_t, int32_t,
                         AEDesc *, AEBuildError *, const char *, ...);
int32_t vAEBuildAppleEvent(uint32_t, uint32_t, DescType, const void *, Size, int16_t, int32_t,
                          AEDesc *, AEBuildError *, const char *, va_list);
#ifdef __cplusplus
}
#endif
