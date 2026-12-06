/* SPDX-License-Identifier: MIT -- ApplicationServices Print Manager, Process Manager, HIShape & UAZoom compat. */
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ApplicationServices/Processes.h>
#import <AppKit/NSApplication.h>
#import <AppKit/NSRunningApplication.h>
#include <libproc.h>
#include <unistd.h>
#include <string.h>

typedef struct { double top, left, bottom, right; } PMRect;
typedef struct { double hRes, vRes; } PMResolution;
typedef uint16_t PMOrientation;
typedef uint16_t PMDestinationType;
typedef int32_t OSStatus;

/* ---------------- Print Manager Objects ---------------- */
@interface MinePMObject : NSObject
@end
@implementation MinePMObject
@end

@interface MinePMPaper : MinePMObject {
@public
    NSString *paperID;
    NSString *printerID;
    NSString *name;
    NSString *ppdName;
    double width, height;
    PMRect margins;
}
@end
@implementation MinePMPaper
- (instancetype)init {
    if ((self = [super init])) {
        paperID = [@"na-letter" retain];
        printerID = [@"MineVirtualPrinter" retain];
        name = [@"US Letter" retain];
        ppdName = @"Letter";
        width = 612.0; height = 792.0;
        margins = (PMRect){36.0, 36.0, 36.0, 36.0};
    }
    return self;
}
- (void)dealloc { [paperID release]; [printerID release]; [name release]; [super dealloc]; }
@end

@interface MinePMPrinter : MinePMObject {
@public
    NSString *printerID;
    NSArray *papers;
}
@end
@implementation MinePMPrinter
- (instancetype)init {
    if ((self = [super init])) {
        printerID = [@"MineVirtualPrinter" retain];
        MinePMPaper *letter = [[[MinePMPaper alloc] init] autorelease];
        MinePMPaper *a4 = [[[MinePMPaper alloc] init] autorelease];
        [a4->paperID release]; a4->paperID = [@"iso-a4" retain];
        [a4->name release]; a4->name = [@"A4" retain];
        a4->ppdName = @"A4";
        a4->width = 595.28; a4->height = 841.89;
        papers = [@[letter, a4] retain];
    }
    return self;
}
- (void)dealloc { [printerID release]; [papers release]; [super dealloc]; }
@end

@interface MinePMPageFormat : MinePMObject {
@public
    MinePMPaper *paper;
    PMOrientation orientation;
    double scale;
}
@end
@implementation MinePMPageFormat
- (instancetype)init {
    if ((self = [super init])) {
        paper = [[MinePMPaper alloc] init];
        orientation = 1; /* kPMPortrait */
        scale = 100.0;
    }
    return self;
}
- (void)dealloc { [paper release]; [super dealloc]; }
@end

@interface MinePMPrintSettings : MinePMObject {
@public
    uint32_t copies, firstPage, lastPage, minPage, maxPage;
    BOOL collate;
    NSString *jobName;
}
@end
@implementation MinePMPrintSettings
- (instancetype)init {
    if ((self = [super init])) {
        copies = 1; firstPage = 1; lastPage = UINT32_MAX; collate = NO;
        minPage = 1; maxPage = UINT32_MAX;
        jobName = [@"Document" retain];
    }
    return self;
}
- (void)dealloc { [jobName release]; [super dealloc]; }
@end

@interface MinePMPrintSession : MinePMObject {
@public
    MinePMPrinter *currentPrinter;
    OSStatus lastError;
    PMDestinationType destType;
    NSString *destFormat;
    NSURL *destLocation;
}
@end
@implementation MinePMPrintSession
- (instancetype)init {
    if ((self = [super init])) {
        currentPrinter = [[MinePMPrinter alloc] init];
        destType = 1; /* kPMDestinationPrinter */
        destFormat = [@"application/pdf" retain];
    }
    return self;
}
- (void)dealloc { [currentPrinter release]; [destFormat release]; [destLocation release]; [super dealloc]; }
@end

OSStatus PMRetain(void *object) {
    if (object) [(id)object retain];
    return 0;
}
OSStatus PMRelease(void *object) {
    if (object) [(id)object release];
    return 0;
}
OSStatus PMCreateSession(void **session) {
    if (!session) return -50;
    *session = [[MinePMPrintSession alloc] init];
    return 0;
}
OSStatus PMCreatePageFormat(void **pageFormat) {
    if (!pageFormat) return -50;
    *pageFormat = [[MinePMPageFormat alloc] init];
    return 0;
}
OSStatus PMCreatePageFormatWithPMPaper(void **pageFormat, void *paper) {
    if (!pageFormat) return -50;
    MinePMPageFormat *pf = [[MinePMPageFormat alloc] init];
    if (paper && [(id)paper isKindOfClass:MinePMPaper.class]) {
        [pf->paper release];
        pf->paper = [(MinePMPaper *)paper retain];
    }
    *pageFormat = pf;
    return 0;
}
OSStatus PMCopyPageFormat(void *src, void *dst) {
    if (!src || !dst) return -50;
    MinePMPageFormat *s = (MinePMPageFormat *)src, *d = (MinePMPageFormat *)dst;
    [d->paper release]; d->paper = [s->paper retain];
    d->orientation = s->orientation;
    d->scale = s->scale;
    return 0;
}
OSStatus PMCreatePrintSettings(void **settings) {
    if (!settings) return -50;
    *settings = [[MinePMPrintSettings alloc] init];
    return 0;
}
OSStatus PMCopyPrintSettings(void *src, void *dst) {
    if (!src || !dst) return -50;
    if (src == dst) return 0;
    MinePMPrintSettings *s = (MinePMPrintSettings *)src, *d = (MinePMPrintSettings *)dst;
    d->copies = s->copies; d->firstPage = s->firstPage; d->lastPage = s->lastPage; d->collate = s->collate;
    d->minPage = s->minPage; d->maxPage = s->maxPage;
    [d->jobName release]; d->jobName = [s->jobName copy];
    return 0;
}
OSStatus PMGetOrientation(void *pf, PMOrientation *orientation) {
    if (!pf || !orientation) return -50;
    *orientation = ((MinePMPageFormat *)pf)->orientation;
    return 0;
}
OSStatus PMSetOrientation(void *pf, PMOrientation orientation, Boolean lock) {
    (void)lock;
    if (!pf) return -50;
    ((MinePMPageFormat *)pf)->orientation = orientation;
    return 0;
}
OSStatus PMGetScale(void *pf, double *scale) {
    if (!pf || !scale) return -50;
    *scale = ((MinePMPageFormat *)pf)->scale;
    return 0;
}
OSStatus PMSetScale(void *pf, double scale) {
    if (!pf) return -50;
    ((MinePMPageFormat *)pf)->scale = scale > 0.0 ? scale : 100.0;
    return 0;
}
OSStatus PMGetPageFormatPaper(void *pf, void **paper) {
    if (!pf || !paper) return -50;
    *paper = ((MinePMPageFormat *)pf)->paper;
    return 0;
}
static void computeRects(MinePMPageFormat *pf, BOOL adjusted, BOOL page, PMRect *out) {
    double w = pf && pf->paper ? pf->paper->width : 612.0;
    double h = pf && pf->paper ? pf->paper->height : 792.0;
    PMRect m = pf && pf->paper ? pf->paper->margins : (PMRect){36,36,36,36};
    if (adjusted && pf && (pf->orientation == 2 || pf->orientation == 3)) {
        double tmp = w; w = h; h = tmp;
    }
    double sc = (adjusted && pf && pf->scale > 0.0) ? (100.0 / pf->scale) : 1.0;
    if (page) {
        *out = (PMRect){0.0, 0.0, (h - m.top - m.bottom) * sc, (w - m.left - m.right) * sc};
    } else {
        *out = (PMRect){-m.top * sc, -m.left * sc, (h - m.top) * sc, (w - m.left) * sc};
    }
}
OSStatus PMGetAdjustedPageRect(void *pf, PMRect *r) { if (!r) return -50; computeRects(pf, YES, YES, r); return 0; }
OSStatus PMGetAdjustedPaperRect(void *pf, PMRect *r) { if (!r) return -50; computeRects(pf, YES, NO, r); return 0; }
OSStatus PMGetUnadjustedPageRect(void *pf, PMRect *r) { if (!r) return -50; computeRects(pf, NO, YES, r); return 0; }
OSStatus PMGetUnadjustedPaperRect(void *pf, PMRect *r) { if (!r) return -50; computeRects(pf, NO, NO, r); return 0; }
OSStatus PMPageFormatCreateDataRepresentation(void *pf, CFDataRef *data, uint32_t format) {
    (void)pf; (void)format;
    if (!data) return -50;
    *data = (CFDataRef)[[NSData alloc] init];
    return 0;
}
OSStatus PMPageFormatCreateWithDataRepresentation(CFDataRef data, void **pf) {
    (void)data;
    return PMCreatePageFormat(pf);
}
OSStatus PMSetPageFormatExtendedData(void *pf, uint32_t dataID, uint32_t size, void *theData) {
    (void)pf; (void)dataID; (void)size; (void)theData;
    return 0;
}
OSStatus PMGetCopies(void *ps, uint32_t *copies) {
    if (!ps || !copies) return -50;
    *copies = ((MinePMPrintSettings *)ps)->copies;
    return 0;
}
OSStatus PMSetCopies(void *ps, uint32_t copies, Boolean lock) {
    (void)lock;
    if (!ps) return -50;
    ((MinePMPrintSettings *)ps)->copies = copies ? copies : 1;
    return 0;
}
static uint32_t clipPrintPage(MinePMPrintSettings *settings, uint32_t page) {
    if (page < settings->minPage) return settings->minPage;
    if (page > settings->maxPage) return settings->maxPage;
    return page;
}
OSStatus PMSetPageRange(void *ps, uint32_t minPage, uint32_t maxPage) {
    if (!ps || !minPage || minPage > maxPage) return -50;
    MinePMPrintSettings *settings = (MinePMPrintSettings *)ps;
    settings->minPage = minPage;
    settings->maxPage = maxPage;
    settings->firstPage = clipPrintPage(settings, settings->firstPage);
    settings->lastPage = clipPrintPage(settings, settings->lastPage);
    return 0;
}
OSStatus PMGetPageRange(void *ps, uint32_t *minPage, uint32_t *maxPage) {
    if (!ps || !minPage || !maxPage) return -50;
    MinePMPrintSettings *settings = (MinePMPrintSettings *)ps;
    *minPage = settings->minPage;
    *maxPage = settings->maxPage;
    return 0;
}
OSStatus PMSetFirstPage(void *ps, uint32_t first, Boolean lock) {
    (void)lock;
    if (!ps) return -50;
    MinePMPrintSettings *settings = (MinePMPrintSettings *)ps;
    settings->firstPage = clipPrintPage(settings, first);
    return 0;
}
OSStatus PMSetLastPage(void *ps, uint32_t last, Boolean lock) {
    (void)lock;
    if (!ps) return -50;
    MinePMPrintSettings *settings = (MinePMPrintSettings *)ps;
    settings->lastPage = clipPrintPage(settings, last);
    return 0;
}
OSStatus PMGetFirstPage(void *ps, uint32_t *first) {
    if (!ps || !first) return -50;
    *first = ((MinePMPrintSettings *)ps)->firstPage;
    return 0;
}
OSStatus PMGetLastPage(void *ps, uint32_t *last) {
    if (!ps || !last) return -50;
    *last = ((MinePMPrintSettings *)ps)->lastPage;
    return 0;
}
OSStatus PMGetCollate(void *ps, Boolean *collate) {
    if (!ps || !collate) return -50;
    *collate = ((MinePMPrintSettings *)ps)->collate ? 1 : 0;
    return 0;
}
OSStatus PMPrintSettingsSetJobName(void *ps, CFStringRef name) {
    if (!ps) return -50;
    MinePMPrintSettings *s = (MinePMPrintSettings *)ps;
    [s->jobName release];
    s->jobName = name ? [(NSString *)name copy] : [@"Document" retain];
    return 0;
}
OSStatus PMPaperCreateCustom(void *printer, CFStringRef idStr, CFStringRef name, double width, double height,
                             const PMRect *margins, void **paperP) {
    (void)printer;
    if (!paperP) return -50;
    MinePMPaper *p = [[MinePMPaper alloc] init];
    p->ppdName = nil;
    if (idStr) { [p->paperID release]; p->paperID = [(NSString *)idStr copy]; }
    if (name) { [p->name release]; p->name = [(NSString *)name copy]; }
    if (width > 0) p->width = width;
    if (height > 0) p->height = height;
    if (margins) p->margins = *margins;
    *paperP = p;
    return 0;
}
OSStatus PMPaperCreateLocalizedName(void *paper, void *printer, CFStringRef *paperName) {
    (void)printer;
    if (!paperName) return -50;
    MinePMPaper *p = (MinePMPaper *)paper;
    *paperName = (CFStringRef)[(p && p->name ? p->name : @"US Letter") copy];
    return 0;
}
OSStatus PMPaperGetWidth(void *paper, double *w) { if (!w) return -50; *w = paper ? ((MinePMPaper *)paper)->width : 612.0; return 0; }
OSStatus PMPaperGetHeight(void *paper, double *h) { if (!h) return -50; *h = paper ? ((MinePMPaper *)paper)->height : 792.0; return 0; }
OSStatus PMPaperGetID(void *paper, CFStringRef *idStr) {
    if (!idStr) return -50;
    *idStr = (CFStringRef)(paper ? ((MinePMPaper *)paper)->paperID : @"na-letter");
    return 0;
}
OSStatus PMPaperGetPPDPaperName(void *paper, CFStringRef *paperName) {
    if (!paper || !paperName || ![(id)paper isKindOfClass:MinePMPaper.class]) return -50;
    *paperName = (CFStringRef)((MinePMPaper *)paper)->ppdName;
    return 0;
}
OSStatus PMPaperGetPrinterID(void *paper, CFStringRef *idStr) {
    if (!idStr) return -50;
    *idStr = (CFStringRef)(paper ? ((MinePMPaper *)paper)->printerID : @"MineVirtualPrinter");
    return 0;
}
OSStatus PMPaperGetMargins(void *paper, PMRect *m) {
    if (!m) return -50;
    *m = paper ? ((MinePMPaper *)paper)->margins : (PMRect){36,36,36,36};
    return 0;
}
void *PMPrinterCreateFromPrinterID(CFStringRef printerID) {
    MinePMPrinter *pr = [[MinePMPrinter alloc] init];
    if (printerID) { [pr->printerID release]; pr->printerID = [(NSString *)printerID copy]; }
    return pr;
}
CFStringRef PMPrinterGetID(void *printer) {
    return (CFStringRef)(printer ? ((MinePMPrinter *)printer)->printerID : @"MineVirtualPrinter");
}
OSStatus PMPrinterGetOutputResolution(void *printer, void *printSettings, PMResolution *resolutionP) {
    (void)printer; (void)printSettings;
    if (!resolutionP) return -50;
    resolutionP->hRes = 300.0; resolutionP->vRes = 300.0;
    return 0;
}
OSStatus PMPrinterGetPaperList(void *printer, CFArrayRef *paperList) {
    if (!paperList) return -50;
    MinePMPrinter *pr = (MinePMPrinter *)printer;
    *paperList = (CFArrayRef)(pr ? pr->papers : @[]);
    return 0;
}
OSStatus PMSessionDefaultPageFormat(void *session, void *pf) { (void)session; (void)pf; return 0; }
OSStatus PMSessionDefaultPrintSettings(void *session, void *ps) { (void)session; (void)ps; return 0; }
OSStatus PMSessionValidatePageFormat(void *session, void *pf, Boolean *changed) {
    (void)session; (void)pf;
    if (changed) *changed = 0;
    return 0;
}
OSStatus PMSessionValidatePrintSettings(void *session, void *ps, Boolean *changed) {
    (void)session; (void)ps;
    if (changed) *changed = 0;
    return 0;
}
OSStatus PMSessionGetCurrentPrinter(void *session, void **printer) {
    if (!session || !printer) return -50;
    *printer = ((MinePMPrintSession *)session)->currentPrinter;
    return 0;
}
OSStatus PMSessionSetCurrentPMPrinter(void *session, void *printer) {
    if (!session) return -50;
    MinePMPrintSession *s = (MinePMPrintSession *)session;
    if (printer) [(id)printer retain];
    [s->currentPrinter release];
    s->currentPrinter = (MinePMPrinter *)printer;
    return 0;
}
OSStatus PMSessionCreatePageFormatList(void *session, void *printer, CFArrayRef *list) {
    (void)session; (void)printer;
    if (!list) return -50;
    MinePMPageFormat *pf = [[[MinePMPageFormat alloc] init] autorelease];
    *list = (CFArrayRef)[@[pf] retain];
    return 0;
}
OSStatus PMSessionError(void *session) { return session ? ((MinePMPrintSession *)session)->lastError : -50; }
OSStatus PMSessionSetError(void *session, OSStatus err) {
    if (!session) return -50;
    ((MinePMPrintSession *)session)->lastError = err;
    return 0;
}
OSStatus PMSessionGetDestinationType(void *session, void *ps, PMDestinationType *type) {
    (void)ps;
    if (!session || !type) return -50;
    *type = ((MinePMPrintSession *)session)->destType;
    return 0;
}
OSStatus PMSessionCopyDestinationFormat(void *session, void *ps, CFStringRef *fmt) {
    (void)ps;
    if (!session || !fmt) return -50;
    *fmt = (CFStringRef)[((MinePMPrintSession *)session)->destFormat copy];
    return 0;
}
OSStatus PMSessionCopyDestinationLocation(void *session, void *ps, CFURLRef *loc) {
    (void)ps;
    if (!session || !loc) return -50;
    *loc = (CFURLRef)[((MinePMPrintSession *)session)->destLocation retain];
    return 0;
}
OSStatus PMSessionSetDestination(void *session, void *ps, PMDestinationType type, CFStringRef fmt, CFURLRef loc) {
    (void)ps;
    if (!session) return -50;
    MinePMPrintSession *s = (MinePMPrintSession *)session;
    s->destType = type;
    [s->destFormat release]; s->destFormat = fmt ? [(NSString *)fmt copy] : nil;
    [s->destLocation release]; s->destLocation = loc ? [(NSURL *)loc copy] : nil;
    return 0;
}
OSStatus PMSessionBeginCGDocumentNoDialog(void *session, void *ps, void *pf) { (void)session; (void)ps; (void)pf; return -30870; }
OSStatus PMSessionEndDocumentNoDialog(void *session) { (void)session; return 0; }
OSStatus PMSessionBeginPageNoDialog(void *session, void *pf, const PMRect *pageFrame) { (void)session; (void)pf; (void)pageFrame; return 0; }
OSStatus PMSessionEndPageNoDialog(void *session) { (void)session; return 0; }
OSStatus PMSessionGetCGGraphicsContext(void *session, CGContextRef *context) {
    (void)session;
    if (context) *context = NULL;
    return -30870;
}

/* ---------------- Legacy Process Manager ---------------- */
int32_t CopyProcessName(const ProcessSerialNumber *process, CFStringRef *name) {
    if (!name) return -50;
    *name = NULL;
    pid_t pid;
    int32_t status = GetProcessPID(process, &pid);
    if (status) return status;
    @autoreleasepool {
        NSString *displayName = [NSRunningApplication runningApplicationWithProcessIdentifier:pid].localizedName;
        if (!displayName.length) {
            char buffer[1024];
            if (proc_name(pid, buffer, sizeof(buffer)) > 0)
                displayName = [NSString stringWithUTF8String:buffer];
        }
        pid_t current;
        status = GetProcessPID(process, &current);
        if (status) return status;
        if (!displayName.length) return -600;
        *name = (CFStringRef)[displayName copy];
        return 0;
    }
}

int32_t TransformProcessType(const ProcessSerialNumber *process, ProcessApplicationTransformState state) {
    pid_t pid;
    int32_t status = GetProcessPID(process, &pid);
    if (status) return status;
    if (pid != getpid()) return -606;
    NSApplicationActivationPolicy policy;
    switch (state) {
        case kProcessTransformToForegroundApplication: policy = NSApplicationActivationPolicyRegular; break;
        case kProcessTransformToBackgroundApplication: policy = NSApplicationActivationPolicyProhibited; break;
        case kProcessTransformToUIElementApplication: policy = NSApplicationActivationPolicyAccessory; break;
        default: return -50;
    }
    return [[NSApplication sharedApplication] setActivationPolicy:policy] ? 0 : -50;
}

int16_t GetFrontProcess(ProcessSerialNumber *psn) {
    return GetCurrentProcess(psn);
}
int16_t SetFrontProcess(const ProcessSerialNumber *psn) {
    (void)psn;
    return 0;
}
int16_t GetNextProcess(ProcessSerialNumber *psn) {
    if (!psn) return -50;
    if (psn->highLongOfPSN == 0 && psn->lowLongOfPSN == kNoProcess) {
        return GetCurrentProcess(psn);
    }
    psn->highLongOfPSN = 0;
    psn->lowLongOfPSN = kNoProcess;
    return -600; /* procNotFound */
}
int16_t GetProcessInformation(const ProcessSerialNumber *psn, void *info) {
    (void)psn; (void)info;
    return -600;
}
CFDictionaryRef ProcessInformationCopyDictionary(const ProcessSerialNumber *psn, uint32_t infoToReturn) {
    (void)infoToReturn;
    pid_t pid = 0;
    if (!psn || GetProcessPID(psn, &pid) != 0) pid = getpid();
    NSBundle *main = [NSBundle mainBundle];
    NSMutableDictionary *d = [[NSMutableDictionary alloc] init];
    d[@"pid"] = @(pid);
    if (main.bundleIdentifier) d[@"CFBundleIdentifier"] = main.bundleIdentifier;
    if (main.bundlePath) d[@"BundlePath"] = main.bundlePath;
    if (main.executablePath) d[@"CFBundleExecutable"] = main.executablePath;
    return (CFDictionaryRef)d;
}

/* ---------------- HIShape ---------------- */
@interface MineHIShape : NSObject {
@public CGRect rect;
}
@end
@implementation MineHIShape
@end

void *HIShapeCreateWithRect(const CGRect *inRect) {
    MineHIShape *s = [[MineHIShape alloc] init];
    s->rect = inRect ? *inRect : CGRectZero;
    return s;
}
void *HIShapeCreateIntersection(void *shape1, void *shape2) {
    MineHIShape *s = [[MineHIShape alloc] init];
    CGRect r1 = shape1 ? ((MineHIShape *)shape1)->rect : CGRectZero;
    CGRect r2 = shape2 ? ((MineHIShape *)shape2)->rect : CGRectZero;
    s->rect = CGRectIntersection(r1, r2);
    return s;
}
Boolean HIShapeIsEmpty(void *shape) {
    if (!shape) return 1;
    CGRect r = ((MineHIShape *)shape)->rect;
    return CGRectIsEmpty(r) ? 1 : 0;
}

/* ---------------- Universal Access Zoom ---------------- */
Boolean UAZoomEnabled(void) { return 0; }
OSStatus UAZoomChangeFocus(const CGRect *inHighlightRect, const CGRect *inFocusRect, uint32_t inType) {
    (void)inHighlightRect; (void)inFocusRect; (void)inType;
    return 0;
}
