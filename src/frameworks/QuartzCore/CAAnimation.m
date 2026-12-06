/* SPDX-License-Identifier: MIT -- independent Core Animation value objects. */
#import <QuartzCore/QuartzCore.h>
#import <Foundation/Foundation.h>
#import "../Foundation/FoundationPrivate.h"
#import <objc/runtime.h>
#include <string.h>
#include <math.h>

NSString *const kCAAnimationLinear=@"linear",*const kCAAnimationDiscrete=@"discrete",*const kCAAnimationPaced=@"paced",*const kCAAnimationCubic=@"cubic",*const kCAAnimationCubicPaced=@"cubicPaced";
NSString *const kCAAnimationRotateAuto=@"auto",*const kCAAnimationRotateAutoReverse=@"autoReverse";
NSString *const kCATransition=@"transition";
NSString *const kCAValueFunctionRotateZ=@"rotateZ";
NSString *const kCATransitionFade=@"fade",*const kCATransitionMoveIn=@"moveIn",*const kCATransitionPush=@"push",*const kCATransitionReveal=@"reveal";
NSString *const kCATransitionFromRight=@"fromRight",*const kCATransitionFromLeft=@"fromLeft",*const kCATransitionFromTop=@"fromTop",*const kCATransitionFromBottom=@"fromBottom";
CFTimeInterval CACurrentMediaTime(void){return NSProcessInfo.processInfo.systemUptime;}

@implementation CAAnimation {
    NSMutableDictionary *_extraValues;
}
+ (instancetype)animation{return [[[self alloc] init] autorelease];}
+ (BOOL)supportsSecureCoding{return YES;}
+ (id)defaultValueForKey:(NSString *)key {
 if([key isEqualToString:@"speed"])return @1;
 if([key isEqualToString:@"removedOnCompletion"])return @YES;
 if([key isEqualToString:@"fillMode"])return kCAFillModeRemoved;
 return nil;
}
+ (BOOL)needsDisplayForKey:(NSString *)key{return NO;}
+ (BOOL)shouldArchiveValueForKey:(NSString *)key{return YES;}
- (instancetype)init{if((self=[super init])){_speed=1;_removedOnCompletion=YES;_fillMode=[kCAFillModeRemoved copy];_extraValues=[NSMutableDictionary new];}return self;}
- (NSArray *)mineCodingKeys{return @[@"beginTime",@"duration",@"timeOffset",@"repeatDuration",@"speed",@"repeatCount",@"autoreverses",@"fillMode",@"removedOnCompletion",@"timingFunction"];}
- (id)copyWithZone:(NSZone *)zone {
 CAAnimation *copy=[[[self class] alloc] init];
 for(NSString *key in [self mineCodingKeys])[copy setValue:[self valueForKey:key] forKey:key];
 copy.delegate=self.delegate;copy.preferredFrameRateRange=self.preferredFrameRateRange;
 [copy->_extraValues release];copy->_extraValues=[_extraValues mutableCopy];return copy;
}
- (void)encodeWithCoder:(NSCoder *)coder{for(NSString *key in [self mineCodingKeys])if([[self class] shouldArchiveValueForKey:key])[coder encodeObject:[self valueForKey:key] forKey:key];[coder encodeObject:_extraValues forKey:@"MineExtraValues"];}
- (instancetype)initWithCoder:(NSCoder *)coder{if((self=[self init])){for(NSString *key in [self mineCodingKeys])if([coder containsValueForKey:key])[self setValue:[coder decodeObjectForKey:key] forKey:key];id values=[coder decodeObjectForKey:@"MineExtraValues"];if([values isKindOfClass:NSDictionary.class])[_extraValues addEntriesFromDictionary:values];}return self;}
- (id)valueForUndefinedKey:(NSString *)key{return _extraValues[key];}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key{if(value)_extraValues[key]=value;else [_extraValues removeObjectForKey:key];}
- (void)runActionForKey:(NSString *)event object:(id)object arguments:(NSDictionary *)arguments{if([object isKindOfClass:CALayer.class])[object addAnimation:self forKey:event];else mineRaise(NSInvalidArgumentException,@"CAAnimation action requires a layer");}
- (void)dealloc{[_delegate release];[_timingFunction release];[_fillMode release];[_extraValues release];[super dealloc];}
@end
@implementation CAValueFunction
+ (instancetype)functionWithName:(NSString *)name {
    if (![name isEqualToString:kCAValueFunctionRotateZ]) return nil;
    CAValueFunction *function = [[[self alloc] init] autorelease];
    function->_name = [name copy];
    return function;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"name"];
        if (![name isEqualToString:kCAValueFunctionRotateZ]) {
            [self release];
            return nil;
        }
        _name = [name copy];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_name forKey:@"name"]; }
- (id)copyWithZone:(NSZone *)zone { (void)zone; return [self retain]; }
- (void)dealloc { [_name release]; [super dealloc]; }
@end
@implementation CAPropertyAnimation
+ (instancetype)animationWithKeyPath:(NSString *)path{CAPropertyAnimation *a=[self animation];a.keyPath=path;return a;}
- (NSArray *)mineCodingKeys{return [[super mineCodingKeys] arrayByAddingObjectsFromArray:@[@"keyPath",@"additive",@"cumulative",@"valueFunction"]];}
- (void)dealloc{[_keyPath release];[_valueFunction release];[super dealloc];}
@end
@implementation CABasicAnimation
- (NSArray *)mineCodingKeys{return [[super mineCodingKeys] arrayByAddingObjectsFromArray:@[@"fromValue",@"toValue",@"byValue"]];}
- (void)dealloc{[_fromValue release];[_toValue release];[_byValue release];[super dealloc];}
@end
@implementation CASpringAnimation
- (instancetype)init{if((self=[super init])){_mass=1;_stiffness=100;_damping=10;}return self;}
- (NSArray *)mineCodingKeys{return [[super mineCodingKeys] arrayByAddingObjectsFromArray:@[@"mass",@"stiffness",@"damping",@"initialVelocity"]];}
- (void)setMass:(CGFloat)value{if(!(value>0)||!isfinite(value))mineRaise(NSInvalidArgumentException,@"Spring mass must be positive");_mass=value;}
- (void)setStiffness:(CGFloat)value{if(!(value>0)||!isfinite(value))mineRaise(NSInvalidArgumentException,@"Spring stiffness must be positive");_stiffness=value;}
- (void)setDamping:(CGFloat)value{if(value<0||!isfinite(value))mineRaise(NSInvalidArgumentException,@"Spring damping must be non-negative");_damping=value;}
- (void)setInitialVelocity:(CGFloat)value{if(!isfinite(value))mineRaise(NSInvalidArgumentException,@"Spring velocity must be finite");_initialVelocity=value;}
- (CFTimeInterval)settlingDuration{
    double m=_mass>0?_mass:1,k=_stiffness>0?_stiffness:100,c=_damping>=0?_damping:10;
    double w0=sqrt(k/m),zeta=c/(2*sqrt(k*m)),amp=hypot(1,_initialVelocity);
    if(!(w0>0)||!isfinite(w0)||!isfinite(zeta))return 0;
    double decay=zeta>0?zeta*w0:w0*0.05;
    double t=-log(0.001/fmax(amp,0.001))/decay;
    return t>0&&isfinite(t)?fmin(t,30):0;
}
@end
@implementation CAKeyframeAnimation
@synthesize path=_path;
- (instancetype)init{if((self=[super init]))_calculationMode=[kCAAnimationLinear copy];return self;}
- (NSArray *)mineCodingKeys{return [[super mineCodingKeys] arrayByAddingObjectsFromArray:@[@"values",@"keyTimes",@"timingFunctions",@"calculationMode",@"rotationMode",@"tensionValues",@"continuityValues",@"biasValues"]];}
- (CGPathRef)path{return _path;}
- (void)setPath:(CGPathRef)value{if(_path==value)return;CGPathRef copy=value?CGPathCreateCopy(value):NULL;CGPathRelease(_path);_path=copy;}
- (id)copyWithZone:(NSZone *)zone{CAKeyframeAnimation *a=[super copyWithZone:zone];a.path=_path;return a;}
- (void)dealloc{[_values release];[_keyTimes release];[_timingFunctions release];[_calculationMode release];[_rotationMode release];[_tensionValues release];[_continuityValues release];[_biasValues release];CGPathRelease(_path);[super dealloc];}
@end
@implementation CAAnimationGroup
- (NSArray *)mineCodingKeys{return [[super mineCodingKeys] arrayByAddingObject:@"animations"];}
- (id)copyWithZone:(NSZone *)zone{CAAnimationGroup *a=[super copyWithZone:zone];NSMutableArray *items=[NSMutableArray array];for(CAAnimation *item in _animations){id copy=[item copy];[items addObject:copy];[copy release];}a.animations=items;return a;}
- (void)dealloc{[_animations release];[super dealloc];}
@end
@implementation CATransition
- (instancetype)init{if((self=[super init])){_type=[kCATransitionFade copy];_endProgress=1;}return self;}
- (NSArray *)mineCodingKeys{return [[super mineCodingKeys] arrayByAddingObjectsFromArray:@[@"type",@"subtype",@"startProgress",@"endProgress",@"filter"]];}
- (void)dealloc{[_type release];[_subtype release];[_filter release];[super dealloc];}
@end

@implementation NSValue (MineCATransform3D)
+ (NSValue *)valueWithCATransform3D:(CATransform3D)t{return [self valueWithBytes:&t objCType:@encode(CATransform3D)];}
- (CATransform3D)CATransform3DValue{CATransform3D t=CATransform3DIdentity;if(!strcmp(self.objCType,@encode(CATransform3D)))[self getValue:&t size:sizeof(t)];return t;}
@end

/* Path topology is prepared once when an animation is attached. Curve values
 * remain analytic; a monotone 64-sample table supplies arc-length inversion. */
typedef struct {CGPoint from,c1,c2,to;double before,length,arc[65];BOOL curve;} MineCAPathSegment;
typedef struct {MineCAPathSegment *segments;NSUInteger count,capacity;CGPoint current,head;} MineCAPathBuilder;
static CGPoint pathPoint(MineCAPathSegment s,double t){if(!s.curve)return(CGPoint){s.from.x+(s.to.x-s.from.x)*t,s.from.y+(s.to.y-s.from.y)*t};double u=1-t;return(CGPoint){u*u*u*s.from.x+3*u*u*t*s.c1.x+3*u*t*t*s.c2.x+t*t*t*s.to.x,u*u*u*s.from.y+3*u*u*t*s.c1.y+3*u*t*t*s.c2.y+t*t*t*s.to.y};}
static void collectPath(void *raw,const CGPathElement *element){MineCAPathBuilder *b=raw;if(element->type==kCGPathElementMoveToPoint){b->current=b->head=element->points[0];return;}if(b->count==b->capacity){NSUInteger next=b->capacity?b->capacity*2:8;if(next<b->capacity||next>SIZE_MAX/sizeof(MineCAPathSegment))mineRaise(NSMallocException,@"Animation path exceeds address space");void *p=realloc(b->segments,next*sizeof(MineCAPathSegment));if(!p)mineRaise(NSMallocException,@"Animation path allocation failed");b->segments=p;b->capacity=next;}MineCAPathSegment s={0};s.from=b->current;
 if(element->type==kCGPathElementAddLineToPoint)s.to=element->points[0];else if(element->type==kCGPathElementCloseSubpath)s.to=b->head;else if(element->type==kCGPathElementAddQuadCurveToPoint){CGPoint c=element->points[0];s.to=element->points[1];s.c1=(CGPoint){s.from.x+(c.x-s.from.x)*2/3,s.from.y+(c.y-s.from.y)*2/3};s.c2=(CGPoint){s.to.x+(c.x-s.to.x)*2/3,s.to.y+(c.y-s.to.y)*2/3};s.curve=YES;}else{s.c1=element->points[0];s.c2=element->points[1];s.to=element->points[2];s.curve=YES;}
 CGPoint previous=s.from;for(int i=1;i<=64;++i){CGPoint p=pathPoint(s,i/64.);s.arc[i]=s.arc[i-1]+hypot(p.x-previous.x,p.y-previous.y);previous=p;}s.length=s.arc[64];if(b->count){MineCAPathSegment *last=b->segments+b->count-1;s.before=last->before+last->length;}b->segments[b->count++]=s;b->current=s.to;
}
NSData *mineCAKeyframePathData(CGPathRef path){MineCAPathBuilder builder={0};@try{CGPathApply(path,&builder,collectPath);return [NSData dataWithBytes:builder.segments length:builder.count*sizeof(MineCAPathSegment)];}@finally{free(builder.segments);}}
NSUInteger mineCAKeyframePathSegmentCount(NSData *data){return data.length/sizeof(MineCAPathSegment);}
CGPoint mineCAKeyframePathSample(NSData *data,double fraction,NSArray *keyTimes,BOOL paced,BOOL discrete,double *angle){NSUInteger count=mineCAKeyframePathSegmentCount(data);if(!count){if(angle)*angle=0;return(CGPoint){0,0};}const MineCAPathSegment *segments=data.bytes;double t=fmax(0,fmin(1,fraction)),local=0;NSUInteger index=0;
 if(paced){double total=segments[count-1].before+segments[count-1].length,distance=t*total;while(index+1<count&&segments[index].before+segments[index].length<distance)++index;const MineCAPathSegment *s=segments+index;double at=distance-s->before;int i=1;while(i<64&&s->arc[i]<at)++i;double lo=s->arc[i-1],hi=s->arc[i];local=((i-1)+(hi>lo?(at-lo)/(hi-lo):0))/64.;}
 else if(keyTimes.count==count+1){while(index+1<count&&[keyTimes[index+1] doubleValue]<=t)++index;double lo=[keyTimes[index] doubleValue],hi=[keyTimes[index+1] doubleValue];local=hi>lo?(t-lo)/(hi-lo):0;}
 else{double at=t*count;index=(NSUInteger)floor(at);if(index>=count)index=count-1;local=at-index;}
 if(discrete)local=t>=1?1:0;MineCAPathSegment s=segments[index];local=fmax(0,fmin(1,local));
 if(angle){double x,y,u=1-local;if(s.curve){x=3*u*u*(s.c1.x-s.from.x)+6*u*local*(s.c2.x-s.c1.x)+3*local*local*(s.to.x-s.c2.x);y=3*u*u*(s.c1.y-s.from.y)+6*u*local*(s.c2.y-s.c1.y)+3*local*local*(s.to.y-s.c2.y);}else{x=s.to.x-s.from.x;y=s.to.y-s.from.y;}*angle=atan2(y,x);}
 return pathPoint(s,local);
}
