/* SPDX-License-Identifier: MIT
 * Shared UTI graph, tag queries and generic bundle declarations. Independently authored.
 * This is a subset of the system database. Dynamic identifiers use Mine's opaque,
 * reversible dyn.mine encoding; native Apple dyn.* encoding is not implemented.
 */
#import <Foundation/Foundation.h>
#import <CoreServices/UTType.h>
#include <string.h>
CFStringRef const kUTTypeItem=(CFStringRef)@"public.item";
CFStringRef const kUTTypeContent=(CFStringRef)@"public.content";
CFStringRef const kUTTypeData=(CFStringRef)@"public.data";
CFStringRef const kUTTypeDirectory=(CFStringRef)@"public.directory";
CFStringRef const kUTTypeFolder=(CFStringRef)@"public.folder";
CFStringRef const kUTTypePackage=(CFStringRef)@"com.apple.package";
CFStringRef const kUTTypeBundle=(CFStringRef)@"com.apple.bundle";
CFStringRef const kUTTypeApplication=(CFStringRef)@"com.apple.application";
CFStringRef const kUTTypeText=(CFStringRef)@"public.text";
CFStringRef const kUTTypePlainText=(CFStringRef)@"public.plain-text";
CFStringRef const kUTTypeUTF8PlainText=(CFStringRef)@"public.utf8-plain-text";
CFStringRef const kUTTypeUTF16PlainText=(CFStringRef)@"public.utf16-plain-text";
CFStringRef const kUTTypePICT=(CFStringRef)@"com.apple.pict";
CFStringRef const kUTTypeXML=(CFStringRef)@"public.xml";
CFStringRef const kUTTypeImage=(CFStringRef)@"public.image";
CFStringRef const kUTTypeJPEG=(CFStringRef)@"public.jpeg";
CFStringRef const kUTTypeJPEG2000=(CFStringRef)@"public.jpeg-2000";
CFStringRef const kUTTypePNG=(CFStringRef)@"public.png";
CFStringRef const kUTTypeTIFF=(CFStringRef)@"public.tiff";
CFStringRef const kUTTypeGIF=(CFStringRef)@"com.compuserve.gif";
CFStringRef const kUTTypeBMP=(CFStringRef)@"com.microsoft.bmp";
CFStringRef const kUTTypeICO=(CFStringRef)@"com.microsoft.ico";
CFStringRef const kUTTypeICNS=(CFStringRef)@"com.apple.icns";
CFStringRef const kUTTypeAppleICNS=(CFStringRef)@"com.apple.icns";
CFStringRef const kUTTypeQuickTimeImage=(CFStringRef)@"com.apple.quicktime-image";
CFStringRef const kUTTypeRawImage=(CFStringRef)@"public.camera-raw-image";
CFStringRef const kUTTypeSVG=(CFStringRef)@"public.svg-image";
CFStringRef const kUTTypeMovie=(CFStringRef)@"public.movie";
CFStringRef const kUTTypeVideo=(CFStringRef)@"public.video";
CFStringRef const kUTTypeAudio=(CFStringRef)@"public.audio";
CFStringRef const kUTTypeQuickTimeMovie=(CFStringRef)@"com.apple.quicktime-movie";
CFStringRef const kUTTypeMPEG=(CFStringRef)@"public.mpeg";
CFStringRef const kUTTypeMP3=(CFStringRef)@"public.mp3";
CFStringRef const kUTTypeMPEG4Audio=(CFStringRef)@"public.mpeg-4-audio";
CFStringRef const kUTTypeAIFF=(CFStringRef)@"public.aiff-audio";
CFStringRef const kUTTypeWAV=(CFStringRef)@"com.microsoft.waveform-audio";
CFStringRef const kUTTypePDF=(CFStringRef)@"com.adobe.pdf";
CFStringRef const kUTTypeFileURL=(CFStringRef)@"public.file-url";
CFStringRef const kUTTypeResolvable=(CFStringRef)@"com.apple.resolvable";
CFStringRef const kUTTagClassFilenameExtension=(CFStringRef)@"public.filename-extension";
CFStringRef const kUTTagClassMIMEType=(CFStringRef)@"public.mime-type";
CFStringRef const kUTTagClassOSType=(CFStringRef)@"com.apple.ostype";
@interface MineUTIRegistry:NSObject @end
@implementation MineUTIRegistry @end
static NSMutableDictionary *records;
static NSMutableArray *order;
static BOOL bundleRead;
static NSSet *systemIDs;
static NSArray *strings(id x) { if([x isKindOfClass:NSString.class])return @[x];if([x isKindOfClass:NSArray.class]){NSMutableArray *a=[NSMutableArray array];for(id y in x)if([y isKindOfClass:NSString.class])[a addObject:y];return a;}return @[]; }
static NSString *identifier(id x) { if(![x isKindOfClass:NSString.class]||![x length])return nil;for(NSUInteger i=0;i<[x length];i++){unichar c=[x characterAtIndex:i];if(c<128&&!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='.'||c=='-'))return nil;}return [x lowercaseString]; }
static void add(NSString *ident,NSArray *parents,NSDictionary *tags,NSString *description,BOOL replace,BOOL dynamic) {
    ident=identifier(ident);if(!ident||(!replace&&records[ident]))return;
    NSMutableArray *p=[NSMutableArray array];for(id x in parents){NSString *i=identifier(x);if(i&&![p containsObject:i])[p addObject:i];}
    NSMutableDictionary *t=[NSMutableDictionary dictionary];for(id k in tags)if([k isKindOfClass:NSString.class]){NSArray *a=strings(tags[k]);if(a.count)t[k]=a;}
    if(!records[ident])[order addObject:ident];
    records[ident]=@{@"UTTypeIdentifier":ident,@"UTTypeConformsTo":p,@"UTTypeTagSpecification":t,@"UTTypeDescription":description?:ident,@"MineDynamic":@(dynamic)};
}
static void ingest(id declarations,BOOL replace) {
    if(![declarations isKindOfClass:NSArray.class])return;
    for(id d in declarations)if([d isKindOfClass:NSDictionary.class]&&![systemIDs containsObject:identifier(d[@"UTTypeIdentifier"])])add(d[@"UTTypeIdentifier"],strings(d[@"UTTypeConformsTo"]),[d[@"UTTypeTagSpecification"] isKindOfClass:NSDictionary.class]?d[@"UTTypeTagSpecification"]:@{},[d[@"UTTypeDescription"] isKindOfClass:NSString.class]?d[@"UTTypeDescription"]:nil,replace,NO);
}
static void ensure(void) {
    if(!records){records=[NSMutableDictionary new];order=[NSMutableArray new];
        add(@"public.item",@[],@{},@"Item",NO,NO);
        add(@"public.content",@[],@{},@"Content",NO,NO);
        add(@"public.data",@[@"public.item"],@{},@"Data",NO,NO);
        add(@"public.archive",@[@"public.data"],@{},@"Archive",NO,NO);
        add(@"public.zip-archive", @[@"public.archive"], @{}, @"ZIP Archive", NO, NO);
        add(@"com.pkware.zip-archive", @[@"public.zip-archive"],
            @{@"public.filename-extension": @[@"zip"], @"public.mime-type": @[@"application/zip"]}, @"ZIP Archive", NO, NO);
        add(@"org.7-zip.7-zip-archive", @[@"public.archive"],
            @{@"public.filename-extension": @[@"7z"], @"public.mime-type": @[@"application/x-7z-compressed"]}, @"7-Zip Archive", NO, NO);
        add(@"com.rarlab.rar-archive", @[@"public.archive"],
            @{@"public.filename-extension": @[@"rar"], @"public.mime-type": @[@"application/vnd.rar", @"application/x-rar-compressed"]}, @"RAR Archive", NO, NO);
        add(@"public.tar-archive", @[@"public.archive"],
            @{@"public.filename-extension": @[@"tar"], @"public.mime-type": @[@"application/x-tar"]}, @"Tar Archive", NO, NO);
        add(@"org.gnu.gnu-zip-archive", @[@"public.archive"],
            @{@"public.filename-extension": @[@"gz"], @"public.mime-type": @[@"application/gzip", @"application/x-gzip"]}, @"Gzip Archive", NO, NO);
        add(@"org.gnu.gnu-zip-tar-archive", @[@"public.archive"],
            @{@"public.filename-extension": @[@"tgz"]}, @"Gzip Tar Archive", NO, NO);
        add(@"public.bookmark",@[@"public.data"],@{},@"Bookmark",NO,NO);
        add(@"public.composite-content",@[@"public.content"],@{},@"CompositeContent",NO,NO);
        add(@"public.directory",@[@"public.item"],@{},@"Directory",NO,NO);
        add(@"public.folder",@[@"public.directory"],@{},@"Folder",NO,NO);
        add(@"com.apple.package",@[@"public.directory"],@{},@"Package",NO,NO);
        add(@"com.apple.bundle",@[@"public.directory"],@{},@"Bundle",NO,NO);
        add(@"public.executable",@[],@{},@"Executable",NO,NO);
        add(@"com.apple.application",@[@"public.executable"],@{},@"Application",NO,NO);
        add(@"com.apple.application-bundle",@[@"com.apple.package",@"com.apple.bundle",@"com.apple.application"],@{@"public.filename-extension":@[@"app"]},@"ApplicationBundle",NO,NO);
        add(@"public.unix-executable", @[@"public.data", @"public.executable"], @{}, @"Unix Executable", NO, NO);
        add(@"public.text",@[@"public.data",@"public.content"],@{},@"Text",NO,NO);
        add(@"public.plain-text",@[@"public.text"],@{@"public.filename-extension":@[@"txt",@"text"],@"public.mime-type":@[@"text/plain"]},@"PlainText",NO,NO);
        add(@"public.utf8-plain-text", @[@"public.plain-text"], @{}, @"UTF-8 Plain Text", NO, NO);
        add(@"public.delimited-values-text", @[@"public.text"], @{}, @"Delimited Text", NO, NO);
        add(@"public.tab-separated-values-text", @[@"public.delimited-values-text"],
            @{@"public.filename-extension": @[@"tsv"], @"public.mime-type": @[@"text/tab-separated-values"]},
            @"Tab-Separated Values", NO, NO);
        add(@"public.rtf", @[@"public.text"], @{@"public.filename-extension": @[@"rtf"],
            @"public.mime-type": @[@"text/rtf", @"application/rtf"]}, @"Rich Text Format", NO, NO);
        add(@"public.json", @[@"public.text"], @{@"public.filename-extension": @[@"json"],
            @"public.mime-type": @[@"application/json"]}, @"JSON", NO, NO);
        add(@"public.yaml", @[@"public.text"], @{@"public.filename-extension": @[@"yaml", @"yml"],
            @"public.mime-type": @[@"application/yaml", @"text/yaml"]}, @"YAML", NO, NO);
        add(@"com.apple.property-list", @[@"public.data"], @{@"public.filename-extension": @[@"plist"]},
            @"Property List", NO, NO);
        add(@"public.source-code", @[@"public.plain-text"], @{}, @"Source Code", NO, NO);
        add(@"public.swift-source", @[@"public.source-code"], @{@"public.filename-extension": @[@"swift"]},
            @"Swift Source", NO, NO);
        add(@"com.netscape.javascript-source", @[@"public.source-code", @"public.executable"],
            @{@"public.filename-extension": @[@"js", @"mjs"], @"public.mime-type": @[@"text/javascript", @"application/javascript"]},
            @"JavaScript", NO, NO);
        add(@"public.script", @[@"public.source-code", @"public.executable"], @{}, @"Script", NO, NO);
        add(@"public.shell-script", @[@"public.script"], @{@"public.filename-extension": @[@"sh", @"bash", @"zsh"]},
            @"Shell Script", NO, NO);
        add(@"public.perl-script", @[@"public.shell-script"], @{@"public.filename-extension": @[@"pl", @"pm"]},
            @"Perl Script", NO, NO);
        add(@"public.python-script", @[@"public.shell-script"], @{@"public.filename-extension": @[@"py", @"pyw"]},
            @"Python Script", NO, NO);
        add(@"public.ruby-script", @[@"public.shell-script"], @{@"public.filename-extension": @[@"rb"]},
            @"Ruby Script", NO, NO);
        add(@"public.php-script", @[@"public.shell-script"], @{@"public.filename-extension": @[@"php"]},
            @"PHP Script", NO, NO);
        add(@"com.apple.applescript.text", @[@"public.script"], @{@"public.filename-extension": @[@"applescript"]},
            @"AppleScript", NO, NO);
        add(@"com.apple.applescript.script", @[@"public.data", @"public.script"],
            @{@"public.filename-extension": @[@"scpt"]}, @"Compiled AppleScript", NO, NO);
        add(@"com.apple.applescript.script-bundle", @[@"com.apple.bundle", @"com.apple.package", @"public.script"],
            @{@"public.filename-extension": @[@"scptd"]}, @"AppleScript Bundle", NO, NO);
        add(@"public.xml",@[@"public.text"],@{@"public.filename-extension":@[@"xml"],@"public.mime-type":@[@"application/xml",@"text/xml"]},@"XML",NO,NO);
        add(@"public.image",@[@"public.data",@"public.content"],@{},@"Image",NO,NO);
        add(@"public.jpeg",@[@"public.image"],@{@"public.filename-extension":@[@"jpeg",@"jpg",@"jpe"],@"public.mime-type":@[@"image/jpeg"]},@"JPEG",NO,NO);
        add(@"public.jpeg-2000",@[@"public.image"],@{@"public.filename-extension":@[@"jp2",@"jpf",@"jpx"],@"public.mime-type":@[@"image/jp2"]},@"JPEG2000",NO,NO);
        add(@"public.png",@[@"public.image"],@{@"public.filename-extension":@[@"png"],@"public.mime-type":@[@"image/png"]},@"PNG",NO,NO);
        add(@"public.tiff",@[@"public.image"],@{@"public.filename-extension":@[@"tif",@"tiff"],@"public.mime-type":@[@"image/tiff"]},@"TIFF",NO,NO);
        add(@"com.adobe.photoshop-image", @[@"public.image"],
            @{@"public.filename-extension": @[@"psd"], @"public.mime-type": @[@"image/vnd.adobe.photoshop"]},
            @"Adobe Photoshop Image", NO, NO);
        add(@"com.compuserve.gif",@[@"public.image"],@{@"public.filename-extension":@[@"gif"],@"public.mime-type":@[@"image/gif"]},@"GIF",NO,NO);
        add(@"com.microsoft.bmp",@[@"public.image"],@{@"public.filename-extension":@[@"bmp"],@"public.mime-type":@[@"image/bmp"]},@"BMP",NO,NO);
        add(@"com.microsoft.ico",@[@"public.image"],@{@"public.filename-extension":@[@"ico"],@"public.mime-type":@[@"image/vnd.microsoft.icon"]},@"ICO",NO,NO);
        add(@"com.apple.icns",@[@"public.image"],@{@"public.filename-extension":@[@"icns"],@"public.mime-type":@[@"image/x-icns"]},@"ICNS",NO,NO);
        add(@"com.apple.quicktime-image", @[@"public.image"],
            @{@"public.filename-extension": @[@"qtif", @"qti"], @"public.mime-type": @[@"image/x-quicktime"]},
            @"QuickTime Image", NO, NO);
        add(@"public.camera-raw-image", @[@"public.image"], @{}, @"Camera Raw Image", NO, NO);
        add(@"public.html",@[@"public.text"],@{@"public.filename-extension":@[@"html",@"htm"],@"public.mime-type":@[@"text/html"]},@"HTML Document",NO,NO);
        add(@"com.apple.internet-location",@[@"public.data"],@{@"public.filename-extension":@[@"webloc"]},@"Internet Location",NO,NO);
        add(@"public.svg-image",@[@"public.image",@"public.xml"],@{@"public.filename-extension":@[@"svg",@"svgz"],@"public.mime-type":@[@"image/svg+xml"]},@"SVG",NO,NO);
        add(@"public.heif",@[@"public.image"],@{@"public.filename-extension":@[@"heif"],@"public.mime-type":@[@"image/heif"]},@"HEIF",NO,NO);
        add(@"public.heif-standard",@[@"public.heif"],@{},@"HEIFStandard",NO,NO);
        add(@"public.heic",@[@"public.heif-standard"],@{@"public.filename-extension":@[@"heic"],@"public.mime-type":@[@"image/heic"]},@"HEIC",NO,NO);
        add(@"com.apple.live-photo",@[@"public.image"],@{},@"LivePhoto",NO,NO);
        add(@"public.audiovisual-content",@[@"public.data",@"public.content"],@{},@"AudiovisualContent",NO,NO);
        add(@"public.movie",@[@"public.audiovisual-content"],@{},@"Movie",NO,NO);
        add(@"public.video",@[@"public.movie"],@{},@"Video",NO,NO);
        add(@"public.audio",@[@"public.audiovisual-content"],@{},@"Audio",NO,NO);
        add(@"com.apple.quicktime-movie",@[@"public.movie"],@{@"public.filename-extension":@[@"mov",@"qt"],@"public.mime-type":@[@"video/quicktime"]},@"QuickTimeMovie",NO,NO);
        add(@"public.mpeg",@[@"public.movie"],@{@"public.filename-extension":@[@"mpg",@"mpeg",@"mpe"],@"public.mime-type":@[@"video/mpeg"]},@"MPEG",NO,NO);
        add(@"public.mpeg-2-video",@[@"public.video"],@{@"public.filename-extension":@[@"m2v"]},@"MPEG2Video",NO,NO);
        add(@"public.mpeg-2-transport-stream", @[@"public.movie"],
            @{@"public.filename-extension": @[@"ts", @"m2ts", @"mts"], @"public.mime-type": @[@"video/mp2t"]},
            @"MPEG-2 Transport Stream", NO, NO);
        add(@"public.mpeg-4",@[@"public.movie"],@{@"public.filename-extension":@[@"mp4",@"mpg4"],@"public.mime-type":@[@"video/mp4"]},@"MPEG4Movie",NO,NO);
        add(@"com.apple.m4v-video",@[@"public.movie"],@{@"public.filename-extension":@[@"m4v"],@"public.mime-type":@[@"video/x-m4v"]},@"M4V",NO,NO);
        add(@"public.avi",@[@"public.movie"],@{@"public.filename-extension":@[@"avi"],@"public.mime-type":@[@"video/x-msvideo"]},@"AVI",NO,NO);
        add(@"public.mp3",@[@"public.audio"],@{@"public.filename-extension":@[@"mp3"],@"public.mime-type":@[@"audio/mpeg"]},@"MP3",NO,NO);
        add(@"public.mpeg-4-audio",@[@"public.audio"],@{@"public.filename-extension":@[@"m4a"],@"public.mime-type":@[@"audio/mp4"]},@"MPEG4Audio",NO,NO);
        add(@"public.aiff-audio",@[@"public.audio"],@{@"public.filename-extension":@[@"aif",@"aiff",@"aifc"],@"public.mime-type":@[@"audio/aiff",@"audio/x-aiff"]},@"AIFF",NO,NO);
        add(@"com.microsoft.waveform-audio",@[@"public.audio"],@{@"public.filename-extension":@[@"wav",@"wave"],@"public.mime-type":@[@"audio/wav",@"audio/x-wav"]},@"WAV",NO,NO);
        add(@"com.adobe.pdf",@[@"public.data",@"public.composite-content"],@{@"public.filename-extension":@[@"pdf"],@"public.mime-type":@[@"application/pdf"]},@"PDF",NO,NO);
        add(@"public.3d-content",@[@"public.content"],@{},@"3DContent",NO,NO);
        add(@"public.url",@[@"public.data"],@{},@"URL",NO,NO);
        add(@"public.file-url",@[@"public.url"],@{},@"FileURL",NO,NO);
        add(@"com.apple.resolvable",@[],@{},@"Resolvable",NO,NO);
        systemIDs=[[NSSet alloc]initWithArray:order];
    }
    if(!bundleRead){bundleRead=YES;NSDictionary *info=NSBundle.mainBundle.infoDictionary;ingest(info[@"UTImportedTypeDeclarations"],NO);ingest(info[@"UTExportedTypeDeclarations"],YES);}
}
static BOOL conforms(NSString *type,NSString *parent,NSMutableSet *seen) {
    type=identifier(type);parent=identifier(parent);if(!type||!parent)return NO;if([type isEqual:parent])return YES;
    if([seen containsObject:type])return NO;[seen addObject:type];
    for(NSString *p in records[type][@"UTTypeConformsTo"])if(conforms(p,parent,seen))return YES;return NO;
}
// The Swift value overlay shares this process-local declaration table with ObjC and C.
Boolean MineUTTypeRegisterExportedIdentifier(CFStringRef type, CFStringRef supertype) {
    NSString *ident = identifier((id)type);
    NSString *parent = identifier((id)supertype);
    if (!ident || (supertype && !parent) || [ident isEqual:parent]) return NO;
    @synchronized(MineUTIRegistry.class) {
        ensure();
        if (records[ident])
            return ![records[ident][@"MineDynamic"] boolValue] &&
                   (!parent || conforms(ident, parent, [NSMutableSet set]));
        if ([ident hasPrefix:@"public."] || [ident hasPrefix:@"dyn."] ||
            [ident hasPrefix:@"com.apple."] || (parent && !records[parent])) return NO;
        add(ident, parent ? @[parent] : @[], @{}, ident, NO, NO);
        return YES;
    }
}
static NSString *tagValue(NSString *tag,NSString *tagClass) { return ([tagClass isEqual:(id)kUTTagClassOSType]||[tagClass isEqual:@"com.apple.nspboard-type"])?tag:[tag lowercaseString]; }
static BOOL validTagClass(NSString *c) { return [c isEqual:(id)kUTTagClassFilenameExtension]||[c isEqual:(id)kUTTagClassMIMEType]||[c isEqual:(id)kUTTagClassOSType]||[c isEqual:@"com.apple.nspboard-type"]; }
// No reverse engineering of Apple's opaque dynamic wire representation.
static NSString *dynamic(NSString *tag,NSString *tagClass,NSString *parent) {
    NSArray *parts=@[tagClass,tag,parent?:@"public.data"];
    NSData *data=[NSJSONSerialization dataWithJSONObject:parts options:0 error:NULL];if(!data)return nil;
    NSMutableString *result=[NSMutableString stringWithString:@"dyn.mine."];
    const unsigned char *b=data.bytes;for(NSUInteger i=0;i<data.length;i++)[result appendFormat:@"%02x",b[i]];
    add(result,@[parts[2]],@{tagClass:@[tag]},nil,NO,YES);return result;
}
static void restore(NSString *ident) {
    if(records[ident]||![ident hasPrefix:@"dyn.mine."])return;
    NSString *hex=[ident substringFromIndex:9];if(hex.length%2)return;
    NSMutableData *data=[NSMutableData dataWithLength:hex.length/2];unsigned char *out=data.mutableBytes;
    for(NSUInteger i=0;i<hex.length;i+=2){unsigned a=0;for(NSUInteger j=0;j<2;j++){unichar c=[hex characterAtIndex:i+j];if(c>='0'&&c<='9')a=a*16+c-'0';else if(c>='a'&&c<='f')a=a*16+c-'a'+10;else return;}out[i/2]=(unsigned char)a;}
    id a=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];if(![a isKindOfClass:NSArray.class]||[a count]!=3)return;
    if(![a[0] isKindOfClass:NSString.class]||![a[1] isKindOfClass:NSString.class]||!identifier(a[2])||!validTagClass(a[0]))return;
    add(ident,@[a[2]],@{a[0]:@[a[1]]},nil,NO,YES);
}
CFDictionaryRef UTTypeCopyDeclaration(CFStringRef u) { @synchronized(MineUTIRegistry.class){ensure();NSString *i=identifier((id)u);if(!i)return NULL;restore(i);return (CFDictionaryRef)[records[i] copy];} }
Boolean UTTypeConformsTo(CFStringRef u,CFStringRef p) { @synchronized(MineUTIRegistry.class){ensure();restore(identifier((id)u));return conforms((id)u,(id)p,[NSMutableSet set]);} }
Boolean UTTypeEqual(CFStringRef a,CFStringRef b){NSString *x=identifier((id)a),*y=identifier((id)b);return x&&y&&[x isEqual:y];}
Boolean UTTypeIsDeclared(CFStringRef u){NSDictionary *d=(id)UTTypeCopyDeclaration(u);BOOL v=d&&![d[@"MineDynamic"] boolValue];[d release];return v;}
Boolean UTTypeIsDynamic(CFStringRef u){NSDictionary *d=(id)UTTypeCopyDeclaration(u);BOOL v=[d[@"MineDynamic"] boolValue];[d release];return v;}
CFArrayRef UTTypeCreateAllIdentifiersForTag(CFStringRef c,CFStringRef t,CFStringRef p) {
    if(p&&!identifier((id)p))return NULL;
    if(![(id)c isKindOfClass:NSString.class]||![(id)t isKindOfClass:NSString.class]||![(id)t length]||!validTagClass((id)c))return NULL;
    @synchronized(MineUTIRegistry.class){ensure();NSString *tag=tagValue((id)t,(id)c);NSMutableArray *result=[NSMutableArray array];
        for(NSString *i in order){if(p&&!conforms(i,(id)p,[NSMutableSet set]))continue;
            for(NSString *v in records[i][@"UTTypeTagSpecification"][(id)c])if([tagValue(v,(id)c) isEqual:tag]){[result addObject:i];break;}}
        if(!result.count){NSString *d=dynamic(tag,(id)c,identifier((id)p));if(d)[result addObject:d];}
        return (CFArrayRef)[result copy];}
}
CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef c,CFStringRef t,CFStringRef p){NSArray *a=(id)UTTypeCreateAllIdentifiersForTag(c,t,p);id v=[[a firstObject] copy];[a release];return (CFStringRef)v;}
CFArrayRef UTTypeCopyAllTagsWithClass(CFStringRef u,CFStringRef c){NSDictionary *d=(id)UTTypeCopyDeclaration(u);id a=[d[@"UTTypeTagSpecification"][(id)c] copy];[d release];return (CFArrayRef)a;}
CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef u,CFStringRef c){NSArray *a=(id)UTTypeCopyAllTagsWithClass(u,c);id t=[[a firstObject] copy];[a release];return (CFStringRef)t;}
CFStringRef UTTypeCopyDescription(CFStringRef u){NSDictionary *d=(id)UTTypeCopyDeclaration(u);id t=[d[@"UTTypeDescription"] copy];[d release];return (CFStringRef)t;}
static const unichar macRomanHigh[128]={0xc4,0xc5,0xc7,0xc9,0xd1,0xd6,0xdc,0xe1,0xe0,0xe2,0xe4,0xe3,0xe5,0xe7,0xe9,0xe8,0xea,0xeb,0xed,0xec,0xee,0xef,0xf1,0xf3,0xf2,0xf4,0xf6,0xf5,0xfa,0xf9,0xfb,0xfc,0x2020,0xb0,0xa2,0xa3,0xa7,0x2022,0xb6,0xdf,0xae,0xa9,0x2122,0xb4,0xa8,0x2260,0xc6,0xd8,0x221e,0xb1,0x2264,0x2265,0xa5,0xb5,0x2202,0x2211,0x220f,0x3c0,0x222b,0xaa,0xba,0x3a9,0xe6,0xf8,0xbf,0xa1,0xac,0x221a,0x192,0x2248,0x2206,0xab,0xbb,0x2026,0xa0,0xc0,0xc3,0xd5,0x152,0x153,0x2013,0x2014,0x201c,0x201d,0x2018,0x2019,0xf7,0x25ca,0xff,0x178,0x2044,0x20ac,0x2039,0x203a,0xfb01,0xfb02,0x2021,0xb7,0x201a,0x201e,0x2030,0xc2,0xca,0xc1,0xcb,0xc8,0xcd,0xce,0xcf,0xcc,0xd3,0xd4,0xf8ff,0xd2,0xda,0xdb,0xd9,0x131,0x2c6,0x2dc,0xaf,0x2d8,0x2d9,0x2da,0xb8,0x2dd,0x2db,0x2c7};
CFStringRef UTCreateStringForOSType(uint32_t code){unichar b[4];for(unsigned i=0;i<4;i++){unsigned x=(code>>(24-i*8))&255;b[i]=x<128?x:macRomanHigh[x-128];}return (CFStringRef)[[NSString alloc]initWithCharacters:b length:4];}
uint32_t UTGetOSTypeFromString(CFStringRef s){if(![(id)s isKindOfClass:NSString.class]||[(id)s length]!=4)return 0;uint32_t code=0;for(unsigned i=0;i<4;i++){unichar c=[(NSString *)s characterAtIndex:i];unsigned b=c;if(c>=128){for(b=128;b<256;b++)if(macRomanHigh[b-128]==c)break;if(b==256)return 0;}code=(code<<8)|b;}return code;}

CFStringRef const kUTTypeVCard=(CFStringRef)@"public.vcard";
CFStringRef const kUTTypeInkText=(CFStringRef)@"com.apple.ink.text";


extern int mine_host_searchfs_set_packages(const char *, size_t);
void MineUTTypeSynchronizeSearchPackages(void) {
    @autoreleasepool {
        @synchronized(MineUTIRegistry.class) {
            ensure();
            NSMutableData *data = [NSMutableData data];
            NSMutableSet *extensions = [NSMutableSet set];
            for (NSString *type in order) {
                if (!conforms(type, @"com.apple.package", [NSMutableSet set])) continue;
                NSDictionary *tags = records[type][@"UTTypeTagSpecification"];
                for (NSString *extension in strings(tags[@"public.filename-extension"])) {
                    NSString *normalized = extension.lowercaseString;
                    if (!normalized.length || [extensions containsObject:normalized]) continue;
                    NSData *encoded = [normalized dataUsingEncoding:NSUTF8StringEncoding];
                    if (!encoded || memchr(encoded.bytes, 0, encoded.length)) continue;
                    [extensions addObject:normalized];
                    [data appendData:encoded];
                    const char terminator = 0;
                    [data appendBytes:&terminator length:1];
                }
            }
            mine_host_searchfs_set_packages(data.bytes, data.length);
        }
    }
}

const CFStringRef kUTTypeHTML = CFSTR("public.html");
const CFStringRef kUTTypeInternetLocation = CFSTR("com.apple.internet-location");
const CFStringRef kUTTypeScalableVectorGraphics = CFSTR("public.svg-image");
