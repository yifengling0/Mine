/* SPDX-License-Identifier: MIT -- Mine implementation using the built guest ICU C API.
 * Public semantics cross-checked against swift-corelibs-foundation 26a599c5 (Apache-2.0 WITH Swift-exception).
 * No Apple closed-source implementation or binary is used. */
#import <Foundation/NSRegularExpression.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSURL.h>
#import "FoundationPrivate.h"
#include <unicode/uregex.h>
#include <vector>
#include <memory>
#include <limits.h>

namespace {
using Units = std::vector<UChar>;
Units units(NSString *s) {
    if (!s) mineRaise(NSInvalidArgumentException, @"String must not be nil");
    if (s.length > INT32_MAX) mineRaise(NSRangeException, @"String exceeds ICU UTF-16 index capacity");
    Units u(s.length); if (s.length) [s getCharacters:(unichar *)u.data() range:NSMakeRange(0,s.length)];
    return u;
}
const UChar *data(const Units& u) { static const UChar empty = 0; return u.empty() ? &empty : u.data(); }
using Regex = std::unique_ptr<URegularExpression, decltype(&uregex_close)>;
NSMatchingFlags flags(URegularExpression *r) {
    UErrorCode e=U_ZERO_ERROR; NSMatchingFlags f=0;
    if (uregex_hitEnd(r,&e)) f|=NSMatchingHitEnd;
    if (uregex_requireEnd(r,&e)) f|=NSMatchingRequiredEnd;
    return U_FAILURE(e) ? NSMatchingInternalError : f;
}
struct Progress {
    void (^block)(NSTextCheckingResult *, NSMatchingFlags, BOOL *);
    BOOL stop;
};
UBool U_CALLCONV progress(const void *v, int32_t steps) {
    Progress *p=(Progress *)v; p->block(nil,NSMatchingProgress,&p->stop); return !p->stop;
}
UBool U_CALLCONV findProgress(const void *v, int64_t index) {
    return progress(v,0);
}
NSMatchingOptions simpleOptions(NSMatchingOptions o) { return o & ~(NSMatchingReportProgress|NSMatchingReportCompletion); }
void appendUnit(NSMutableString *s, unichar c) {
    [s appendString:[NSString stringWithCharacters:&c length:1]];
}
NSString *escape(NSString *s, BOOL pattern) {
    Units u=units(s); NSMutableString *out=[NSMutableString string];
    for (UChar c:u) {
        BOOL special = c=='\\' || c=='$';
        if (pattern) switch(c) {
            case '#':case ' ':case '\t':case '\n':case '\r':case '.':case '^':case '|':case '?':
            case '*':case '+':case '(':case ')':case '[':case ']':case '{':case '}': special=YES;
        }
        if (special) appendUnit(out,'\\'); appendUnit(out,c);
    }
    return [[out copy] autorelease];
}
}
@implementation NSRegularExpression {
    NSString *_pattern;
    NSRegularExpressionOptions _options;
    URegularExpression *_compiled;
    NSUInteger _groups;
}
+ (NSRegularExpression *)regularExpressionWithPattern:(NSString *)p options:(NSRegularExpressionOptions)o error:(NSError **)e {
    return [[[self alloc] initWithPattern:p options:o error:e] autorelease];
}
- (instancetype)initWithPattern:(NSString *)p options:(NSRegularExpressionOptions)o error:(NSError **)error {
    self=[super init]; if (!self) return nil;
    if (error) *error=nil;
    @try {
        Units pattern=units(p); uint32_t f=0;
        if(o&NSRegularExpressionCaseInsensitive)f|=UREGEX_CASE_INSENSITIVE;
        if(o&NSRegularExpressionAllowCommentsAndWhitespace)f|=UREGEX_COMMENTS;
        if(o&NSRegularExpressionIgnoreMetacharacters)f|=UREGEX_LITERAL;
        if(o&NSRegularExpressionDotMatchesLineSeparators)f|=UREGEX_DOTALL;
        if(o&NSRegularExpressionAnchorsMatchLines)f|=UREGEX_MULTILINE;
        if(o&NSRegularExpressionUseUnixLineSeparators)f|=UREGEX_UNIX_LINES;
        if(o&NSRegularExpressionUseUnicodeWordBoundaries)f|=UREGEX_UWORD;
        UErrorCode e=U_ZERO_ERROR; UParseError parse={};
        if(o & ~((NSUInteger)127)) e=U_ILLEGAL_ARGUMENT_ERROR;
        if(U_SUCCESS(e)) _compiled=uregex_open(data(pattern),(int32_t)pattern.size(),f,&parse,&e);
        if(U_FAILURE(e) || !_compiled) {
            if(error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:2048 userInfo:
                [NSDictionary dictionaryWithObjectsAndKeys:@"The regular expression is invalid.",NSLocalizedDescriptionKey,
                    p,@"NSInvalidValue",nil]];
            [self release]; return nil;
        }
        _groups=(NSUInteger)uregex_groupCount(_compiled,&e);
        if(U_FAILURE(e)) mineRaise(NSInternalInconsistencyException,@"ICU capture group query failed");
        _pattern=[p copy]; _options=o;
    } @catch(id exception) { [self release]; @throw; }
    return self;
}
- (void)dealloc { if(_compiled)uregex_close(_compiled); [_pattern release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSString *)pattern { return _pattern; }
- (NSRegularExpressionOptions)options { return _options; }
- (NSUInteger)numberOfCaptureGroups { return _groups; }
+ (NSString *)escapedPatternForString:(NSString *)s { return escape(s,YES); }
+ (NSString *)escapedTemplateForString:(NSString *)s { return escape(s,NO); }
- (void)enumerateMatchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)range
    usingBlock:(void (^)(NSTextCheckingResult *,NSMatchingFlags,BOOL *))block {
    if (!s || !block) mineRaise(NSInvalidArgumentException,@"Matching requires a string and a block");
    mineCheckRange(range,s.length);
    if(o&~((NSUInteger)31))mineRaise(NSInvalidArgumentException,@"Unknown matching options");
    // ICU's look-behind engine does not enforce opaque region boundaries (ICU #6067).
    // With ordinary bounds, give it only the search region, as corelibs does.
    // Transparent/non-anchoring bounds need surrounding text for lookaround/anchors.
    BOOL surrounding=!!(o&(NSMatchingWithTransparentBounds|NSMatchingWithoutAnchoringBounds));
    NSUInteger origin=surrounding ? 0 : range.location;
    Units text=units(surrounding ? s : [s substringWithRange:range]); UErrorCode e=U_ZERO_ERROR;
    Regex re(uregex_clone(_compiled,&e),uregex_close);
    if(!re || U_FAILURE(e)) mineRaise(NSMallocException,@"Cannot clone compiled regular expression");
    uregex_setText(re.get(),data(text),(int32_t)text.size(),&e);
    uregex_setRegion(re.get(),(int32_t)(range.location-origin),(int32_t)(range.location-origin+range.length),&e);
    uregex_useTransparentBounds(re.get(),!!(o&NSMatchingWithTransparentBounds),&e);
    uregex_useAnchoringBounds(re.get(),!(o&NSMatchingWithoutAnchoringBounds),&e);
    Progress context={block,NO}; BOOL stop=NO; NSUInteger anchor=range.location;
    if(o&NSMatchingReportProgress) {
        uregex_setMatchCallback(re.get(),progress,&context,&e);
        uregex_setFindProgressCallback(re.get(),findProgress,&context,&e);
    }
    while(U_SUCCESS(e) && !stop && !context.stop && uregex_findNext(re.get(),&e)) {
        if(U_FAILURE(e))break;
        int32_t begin=uregex_start(re.get(),0,&e),end=uregex_end(re.get(),0,&e);
        if(o&NSMatchingAnchored) { if((NSUInteger)begin+origin!=anchor)break; anchor=(NSUInteger)end+origin; }
        std::vector<NSRange> ranges(_groups+1);
        for(NSUInteger i=0;i<=_groups;++i) {
            int32_t a=uregex_start(re.get(),(int32_t)i,&e),b=uregex_end(re.get(),(int32_t)i,&e);
            ranges[i]=(a<0||b<a) ? NSMakeRange(NSNotFound,0) : NSMakeRange(origin+(NSUInteger)a,(NSUInteger)(b-a));
        }
        if(U_FAILURE(e))break;
        NSTextCheckingResult *result=[NSTextCheckingResult regularExpressionCheckingResultWithRanges:ranges.data()
            count:ranges.size() regularExpression:self];
        block(result,flags(re.get()),&stop);
    }
    if((o&NSMatchingReportCompletion) && !stop && !context.stop) {
        NSMatchingFlags f=U_FAILURE(e) ? NSMatchingInternalError : flags(re.get());
        block(nil,f|NSMatchingCompleted,&stop);
    }
}
- (NSArray *)matchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)r {
    NSMutableArray *a=[NSMutableArray array];
    [self enumerateMatchesInString:s options:simpleOptions(o) range:r usingBlock:
        ^(NSTextCheckingResult *m,NSMatchingFlags f,BOOL *stop){ if(m)[a addObject:m]; }];
    return [[a copy] autorelease];
}
- (NSUInteger)numberOfMatchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)r {
    __block NSUInteger n=0;
    [self enumerateMatchesInString:s options:simpleOptions(o) range:r usingBlock:
        ^(NSTextCheckingResult *m,NSMatchingFlags f,BOOL *stop){ if(m)++n; }]; return n;
}
- (NSTextCheckingResult *)firstMatchInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)r {
    __block NSTextCheckingResult *found=nil;
    [self enumerateMatchesInString:s options:simpleOptions(o) range:r usingBlock:
        ^(NSTextCheckingResult *m,NSMatchingFlags f,BOOL *stop){ if(m){found=[m retain];*stop=YES;} }];
    return [found autorelease];
}
- (NSRange)rangeOfFirstMatchInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)r {
    NSTextCheckingResult *m=[self firstMatchInString:s options:o range:r];return m ? m.range : NSMakeRange(NSNotFound,0);
}
- (NSString *)replacementStringForResult:(NSTextCheckingResult *)result inString:(NSString *)s
    offset:(NSInteger)offset template:(NSString *)templ {
    if(!result || !s)mineRaise(NSInvalidArgumentException,@"Replacement requires result and string");
    Units t=units(templ);NSMutableString *out=[NSMutableString string];
    NSUInteger digits=1; for(NSUInteger n=result.numberOfRanges-1;n>=10;n/=10)++digits;
    for(NSUInteger i=0;i<t.size();++i) {
        UChar c=t[i];
        if(c=='\\') { if(i+1<t.size())appendUnit(out,t[++i]); continue; }
        if(c=='$' && i+1<t.size() && t[i+1]>='0' && t[i+1]<='9') {
            NSUInteger group=0,n=0;
            while(n<digits && i+1<t.size() && t[i+1]>='0' && t[i+1]<='9') {group=group*10+t[++i]-'0';++n;}
            if(group>=result.numberOfRanges)continue;
            NSRange r=[result rangeAtIndex:group];if(r.location==NSNotFound)continue;
            __int128 loc=(__int128)r.location+offset;
            if(loc<0 || loc>NSUIntegerMax)mineRaise(NSRangeException,@"Replacement offset exceeds string bounds");
            r.location=(NSUInteger)loc;mineCheckRange(r,s.length);
            [out appendString:[s substringWithRange:r]];
        } else appendUnit(out,c);
    }
    return [[out copy] autorelease];
}
- (NSUInteger)replaceMatchesInString:(NSMutableString *)s options:(NSMatchingOptions)o range:(NSRange)r
    withTemplate:(NSString *)templ {
    if(!templ)mineRaise(NSInvalidArgumentException,@"Replacement template must not be nil");
    NSArray *matches=[self matchesInString:s options:o range:r];
    NSString *original=[[s copy] autorelease];
    for(NSUInteger i=matches.count;i>0;--i) {
        NSTextCheckingResult *m=[matches objectAtIndex:i-1];
        [s replaceCharactersInRange:m.range withString:[self replacementStringForResult:m inString:original offset:0 template:templ]];
    }
    return matches.count;
}
- (NSString *)stringByReplacingMatchesInString:(NSString *)s options:(NSMatchingOptions)o range:(NSRange)r
    withTemplate:(NSString *)templ {
    NSMutableString *out=[[s mutableCopy] autorelease];
    [self replaceMatchesInString:out options:o range:r withTemplate:templ];return [[out copy] autorelease];
}
@end

namespace {
NSRange trimLink(NSString *text, NSRange range) {
    NSUInteger end = NSMaxRange(range);
    NSInteger parentheses = 0, brackets = 0;
    for (NSUInteger index = range.location; index < end; ++index) {
        switch ([text characterAtIndex:index]) {
            case '(': ++parentheses; break;
            case ')': --parentheses; break;
            case '[': ++brackets; break;
            case ']': --brackets; break;
        }
    }
    while (end > range.location) {
        unichar character = [text characterAtIndex:end - 1];
        if (character == ')' && parentheses < 0) ++parentheses;
        else if (character == ']' && brackets < 0) ++brackets;
        else if (character != '.' && character != ',' && character != ';' && character != '!' &&
                 character != '?' && character != ':' && character != 0x3002 && character != 0xff0c &&
                 character != 0xff01 && character != 0xff1f) break;
        --end;
    }
    return NSMakeRange(range.location, end - range.location);
}

NSURL *linkURL(NSString *candidate) {
    if (!candidate.length) return nil;
    NSString *lower = candidate.lowercaseString;
    if ([lower hasPrefix:@"www."]) candidate = [@"http://" stringByAppendingString:candidate];
    else if ([candidate rangeOfString:@"://"].location == NSNotFound)
        return [NSURL URLWithString:[@"mailto:" stringByAppendingString:candidate]];
    NSURL *url = [NSURL URLWithString:candidate];
    return url.host.length ? url : nil;
}

BOOL validPhone(NSString *phone) {
    NSUInteger digits = 0;
    NSInteger parentheses = 0;
    for (NSUInteger index = 0; index < phone.length; ++index) {
        unichar character = [phone characterAtIndex:index];
        if (character >= '0' && character <= '9') ++digits;
        else if (character == '(') ++parentheses;
        else if (character == ')' && --parentheses < 0) return NO;
    }
    return digits >= 7 && digits <= 15 && parentheses == 0;
}
}

@implementation NSDataDetector
+ (NSDataDetector *)dataDetectorWithTypes:(NSTextCheckingType)types error:(NSError **)error {
    return [[[self alloc] initWithTypes:types error:error] autorelease];
}
- (instancetype)initWithTypes:(NSTextCheckingType)types error:(NSError **)error {
    const NSTextCheckingType supported = NSTextCheckingTypeLink | NSTextCheckingTypePhoneNumber;
    if (!types || (types & ~supported)) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:2048
            userInfo:@{NSLocalizedDescriptionKey:@"This data detector supports links and phone numbers."}];
        [self release];
        return nil;
    }
    // Separate captures identify the result kind while ICU preserves search order and UTF-16 offsets.
    NSString *link = @"(?<![\\w@])(?:(?:(?:https?|ftp)://|www\\.)[^\\s<>\"\\x{3000}]+|"
                      "[\\w.%+-]+@[\\p{L}0-9-]+(?:\\.[\\p{L}0-9-]+)+)";
    NSString *phone = @"(?<![\\w.])(?:\\+?[0-9]|\\([0-9])(?:[0-9(). -]{5,23})[0-9](?![\\w.])";
    NSString *pattern = [NSString stringWithFormat:@"(%@)|(%@)",
        types & NSTextCheckingTypeLink ? link : @"(?!)", types & NSTextCheckingTypePhoneNumber ? phone : @"(?!)"];
    if ((self = [super initWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:error]))
        _checkingTypes = types;
    return self;
}
- (void)enumerateMatchesInString:(NSString *)string options:(NSMatchingOptions)options range:(NSRange)range
                      usingBlock:(void (^)(NSTextCheckingResult *, NSMatchingFlags, BOOL *))block {
    if (!block) mineRaise(NSInvalidArgumentException, @"Matching requires a result block");
    [super enumerateMatchesInString:string options:options range:range
        usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            if (!match) {
                block(nil, flags, stop);
                return;
            }
            if ([match rangeAtIndex:1].location != NSNotFound) {
                NSRange linkRange = trimLink(string, match.range);
                NSURL *url = linkURL([string substringWithRange:linkRange]);
                if (url) block([NSTextCheckingResult linkCheckingResultWithRange:linkRange URL:url], flags, stop);
            } else {
                NSString *phone = [string substringWithRange:match.range];
                if (validPhone(phone))
                    block([NSTextCheckingResult phoneNumberCheckingResultWithRange:match.range phoneNumber:phone], flags, stop);
            }
        }];
}
@end
