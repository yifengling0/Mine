/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "TitlebarAccessoryPrivate.h"
#import "LinearLayout.hpp"
#import <AppKit/NSLayoutConstraint.h>
#import <AppKit/NSLayoutGuide.h>
#import "../Foundation/MineLayoutPrivate.h"
#include <cstdio>
#include <cstdlib>
#include <optional>
#import <objc/runtime.h>
#include <string>
#include <unordered_map>
#include <time.h>

const CGFloat NSViewNoIntrinsicMetric = -1;
struct MineLayoutSolution {
    struct Entry {
        mine::layout::System equations;
        mine::layout::Row values;
    };
    // Layout callbacks can revisit several intermediate geometries on each draw.
    std::vector<Entry> recent;
};
@interface MineViewLayout : NSObject {
  @public
    NSMutableArray *constraints;
    NSMutableDictionary *anchors;
    NSMutableArray *guides;
    BOOL translates, dirty, needsLayout, needsUpdate, solving;
    MineLayoutSolution *lastSolution;
    float hugging[2], compression[2];
}
@end
@implementation MineViewLayout
- (instancetype)init {
    if ((self = [super init])) {
        constraints = [NSMutableArray new];
        anchors = [NSMutableDictionary new];
        translates = dirty = needsLayout = YES;
        hugging[0] = hugging[1] = 250;
        compression[0] = compression[1] = 750;
    }
    return self;
}
- (void)dealloc {
    delete lastSolution;
    [constraints release];
    [anchors release];
    [guides release];
    [super dealloc];
}
@end
static MineViewLayout *layoutInfo(NSView *view, BOOL create) {
    static char key;
    MineViewLayout *info = objc_getAssociatedObject(view, &key);
    if (!info && create) {
        info = [MineViewLayout new];
        objc_setAssociatedObject(view, &key, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [info release];
    }
    return info;
}
static bool dimension(NSLayoutAttribute a) {
    return a == NSLayoutAttributeWidth || a == NSLayoutAttributeHeight;
}
static bool horizontal(NSLayoutAttribute a) {
    return a == NSLayoutAttributeLeft || a == NSLayoutAttributeRight ||
           a == NSLayoutAttributeLeading || a == NSLayoutAttributeTrailing ||
           a == NSLayoutAttributeCenterX;
}
static NSLayoutGuide *layoutGuide(id item) {
    return [item isKindOfClass:NSLayoutGuide.class] ? item : nil;
}
static NSView *itemView(id item) {
    if (NSLayoutGuide *guide = layoutGuide(item)) return guide.owningView;
    return item;
}
static NSView *ownerFor(NSLayoutConstraint *constraint) {
    NSView *a = itemView(constraint.firstItem), *b = itemView(constraint.secondItem);
    if (!a || (constraint.secondAttribute && !b))
        mineRaise(NSInvalidArgumentException, @"Constraint item was deallocated");
    NSView *owner = b ? [a ancestorSharedWithView:b] : a;
    if (!owner) {
        if (std::getenv("MINE_TRACE_LAYOUT")) {
            fprintf(stderr, "mine: constraint without ancestor: %s.%ld parent=%s window=%ld; %s.%ld parent=%s window=%ld\n",
                    NSStringFromClass(a.class).UTF8String, (long)constraint.firstAttribute,
                    NSStringFromClass(a.superview.class).UTF8String ?: "none", (long)a.window.windowNumber,
                    NSStringFromClass(b.class).UTF8String, (long)constraint.secondAttribute,
                    NSStringFromClass(b.superview.class).UTF8String ?: "none", (long)b.window.windowNumber);
        }
        mineRaise(NSInvalidArgumentException, @"Constraint items have no common ancestor");
    }
    return owner;
}

static BOOL validLayoutItem(id item) { return [item isKindOfClass:NSView.class] || layoutGuide(item); }
static id parentLayoutItem(id item) {
    if (NSLayoutGuide *guide = layoutGuide(item)) return guide.owningView;
    return ((NSView *)item).superview;
}
static id layoutOwner(NSLayoutConstraint *constraint) { return ownerFor(constraint); }
static void setLayoutActive(NSLayoutConstraint *constraint, BOOL active) {
    if (active) [ownerFor(constraint) addConstraint:constraint];
    else [(NSView *)mine_layout_installed_owner(constraint) removeConstraint:constraint];
}
static void layoutChanged(NSLayoutConstraint *constraint) { ((NSView *)mine_layout_installed_owner(constraint)).needsLayout = YES; }
static id layoutAnimator(NSLayoutConstraint *constraint) { return mineAnimator(constraint); }
static CGFloat layoutSymbolicConstant(NSLayoutConstraint *constraint, NSString *symbol) {
    id first=constraint.firstItem,second=constraint.secondItem;
        // Resolve after the archive has connected the view hierarchy. A
        // standard gap is 20 points at a container edge, 8 between siblings.
        // These are alignment-rectangle distances, independent of view frames.
        if ([symbol isEqual:@"NSSpace"] && first && second) {
            const NSInteger a=constraint.firstAttribute,b=constraint.secondAttribute;
            const BOOL edge=a==NSLayoutAttributeLeft || a==NSLayoutAttributeRight ||
                a==NSLayoutAttributeLeading || a==NSLayoutAttributeTrailing ||
                a==NSLayoutAttributeTop || a==NSLayoutAttributeBottom;
            if (edge && a==b && (parentLayoutItem(first)==second || parentLayoutItem(second)==first)) {
                id child=parentLayoutItem(first)==second ? first : second;
                // Top-tab bezel decoration uses a twelve-point standard top
                // margin. Its other edges and unbordered tabs use twenty.
                if(a==NSLayoutAttributeTop && [child isKindOfClass:NSTabView.class] &&
                   ((NSTabView *)child).tabViewType==NSTopTabsBezelBorder)
                    return 12;
                return 20;
            }
            const BOOL opposite=(a==NSLayoutAttributeLeft && b==NSLayoutAttributeRight) ||
                (a==NSLayoutAttributeRight && b==NSLayoutAttributeLeft) ||
                (a==NSLayoutAttributeLeading && b==NSLayoutAttributeTrailing) ||
                (a==NSLayoutAttributeTrailing && b==NSLayoutAttributeLeading) ||
                (a==NSLayoutAttributeTop && b==NSLayoutAttributeBottom) ||
                (a==NSLayoutAttributeBottom && b==NSLayoutAttributeTop);
            if (opposite && parentLayoutItem(first) && parentLayoutItem(first)==parentLayoutItem(second))
                return 8;
        }
    mineRaise(NSInternalInconsistencyException, @"Unable to resolve symbolic layout constant");
}
static const MineLayoutCallbacks layoutOperations = {
    validLayoutItem,parentLayoutItem,layoutOwner,setLayoutActive,layoutChanged,layoutSymbolicConstant,layoutAnimator
};
@interface MineAppKitLayoutProvider : NSObject @end
@implementation MineAppKitLayoutProvider
+ (void)load { mine_layout_set_callbacks(&layoutOperations); }
@end
static NSLayoutAnchor *anchor(id item, NSMutableDictionary *anchors, NSInteger attr) {
    NSNumber *key = @(attr);
    NSLayoutAnchor *a = anchors[key];
    if (!a) {
        a = mine_layout_create_anchor(item,attr);
        anchors[key] = a;
    }
    return a;
}

@interface NSLayoutGuide () {
    __weak NSView *_owningView;
    NSString *_identifier;
    NSMutableDictionary *_anchors;
    NSRect _frame;
}
- (void)mineSetFrame:(NSRect)frame;
@end

@implementation NSLayoutGuide
@synthesize frame = _frame, owningView = _owningView, identifier = _identifier;
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super init])) {
        id identifier = [coder decodeObjectForKey:@"NSLayoutGuideIdentifier"];
        if ([identifier isKindOfClass:NSString.class]) self.identifier = identifier;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_identifier forKey:@"NSLayoutGuideIdentifier"];
}
- (void)dealloc {
    [_anchors release];
    [_identifier release];
    [super dealloc];
}
- (void)mineSetFrame:(NSRect)frame { _frame = frame; }

#define GUIDE_ANCHOR(method, type, attribute) \
    - (type *)method { \
        if (!_anchors) _anchors = [NSMutableDictionary new]; \
        return (type *)anchor(self, _anchors, NSLayoutAttribute##attribute); \
    }
GUIDE_ANCHOR(leftAnchor, NSLayoutXAxisAnchor, Left)
GUIDE_ANCHOR(rightAnchor, NSLayoutXAxisAnchor, Right)
GUIDE_ANCHOR(leadingAnchor, NSLayoutXAxisAnchor, Leading)
GUIDE_ANCHOR(trailingAnchor, NSLayoutXAxisAnchor, Trailing)
GUIDE_ANCHOR(centerXAnchor, NSLayoutXAxisAnchor, CenterX)
GUIDE_ANCHOR(topAnchor, NSLayoutYAxisAnchor, Top)
GUIDE_ANCHOR(bottomAnchor, NSLayoutYAxisAnchor, Bottom)
GUIDE_ANCHOR(centerYAnchor, NSLayoutYAxisAnchor, CenterY)
GUIDE_ANCHOR(widthAnchor, NSLayoutDimension, Width)
GUIDE_ANCHOR(heightAnchor, NSLayoutDimension, Height)
#undef GUIDE_ANCHOR
@end

namespace {
using namespace mine::layout;
struct Node {
    NSView *view;
    size_t parent;
    double x, y, w, h, sx, sy;
    size_t xp, xn, yp, yn, width, height;
    NSRect initialBounds;
    BOOL flipped;
    // Constraints and stack distributions measure the same view repeatedly.
    // These values are local to one solve, before any new frames are applied.
    mutable std::optional<NSEdgeInsets> insets;
    mutable std::optional<NSSize> intrinsic;
    NSLayoutGuide *guide = nil;
    NSEdgeInsets alignmentInsets() const {
        if (guide) return {};
        if (!insets) insets = view.alignmentRectInsets;
        return *insets;
    }
    NSSize intrinsicSize() const {
        if (guide) return NSMakeSize(-1, -1);
        if (!intrinsic) intrinsic = view.intrinsicContentSize;
        return *intrinsic;
    }
};
struct Problem {
    System system;
    std::vector<Node> nodes;
    std::unordered_map<id, size_t> indices;
    NSMutableArray *explicitConstraints;
    std::vector<size_t> constrainedSplits;
    std::vector<bool> splitPanes;
    NSView *fixedContent = nil;
    NSView *excludedContent = nil;
    bool hasStack = false;
    std::vector<Equation> *baseRows = nullptr;
    explicit Problem() : explicitConstraints([NSMutableArray array]) {}
    void addBase(Equation row) {
        if (baseRows) baseRows->push_back(std::move(row));
        else system.add(std::move(row));
    }
    void collect(NSView *view, size_t parent, NSLayoutGuide *guide = nil) {
        NSRect frame = guide ? guide.frame : view.frame;
        NSRect bounds = guide ? NSMakeRect(0, 0, frame.size.width, frame.size.height) : view.bounds;
        Node n{view, parent, 0, 0, bounds.size.width, bounds.size.height, 1, 1, 0, 0, 0, 0, 0, 0};
        n.guide = guide;
        n.initialBounds = bounds;
        n.flipped = view.isFlipped;
        if (!nodes.empty()) {
            const Node &p = nodes[parent];
            NSRect b = p.initialBounds;
            n.x = p.x + (NSMinX(frame) - NSMinX(b)) * p.sx;
            n.y = p.y +
                  (p.flipped ? NSMinY(frame) - NSMinY(b) : NSMaxY(b) - NSMaxY(frame)) * p.sy;
            n.w = NSWidth(frame) * p.sx;
            n.h = NSHeight(frame) * p.sy;
            n.sx = bounds.size.width ? n.w / bounds.size.width : p.sx;
            n.sy = bounds.size.height ? n.h / bounds.size.height : p.sy;
            if (!n.sx)
                n.sx = p.sx;
            if (!n.sy)
                n.sy = p.sy;
        }
        n.xp = system.variable();
        n.xn = system.variable();
        n.yp = system.variable();
        n.yn = system.variable();
        n.width = system.variable();
        n.height = system.variable();
        size_t index = nodes.size();
        nodes.push_back(n);
        indices[guide ? (id)guide : (id)view] = index;
        splitPanes.push_back(false);
        if (guide) return;
        const bool boundary = view == excludedContent;
        bool split = !boundary && [view isKindOfClass:NSSplitView.class] &&
                     [(NSSplitView *)view mineUsesConstraintLayout];
        if (split) constrainedSplits.push_back(index);
        if (boundary) return;
        if ([view isKindOfClass:NSStackView.class])
            hasStack = true;
        auto *info = layoutInfo(view, NO);
        if (info) {
            [explicitConstraints addObjectsFromArray:info->constraints];
            for (NSLayoutGuide *guide in info->guides)
                collect(nil, index, guide);
        }
        for (NSView *child in view.subviews)
            collect(child, index);
        if (split)
            for (NSView *pane in [(NSSplitView *)view arrangedSubviews]) {
                auto it = indices.find(pane);
                if (it != indices.end() && nodes[it->second].parent == index &&
                    pane.superview == view && !pane.hidden)
                    splitPanes[it->second] = true;
            }
    }
    static Terms x(const Node &n) {
        return {{n.xp, 1}, {n.xn, -1}};
    }
    static Terms y(const Node &n) {
        return {{n.yp, 1}, {n.yn, -1}};
    }
    static void accumulate(Terms &lhs, const Terms &rhs, double k) {
        for (auto [v, c] : rhs)
            lhs.emplace_back(v, c * k);
    }
    static void appendAttribute(Terms &terms, const Node &n, NSInteger attr, const Node &owner, double factor) {
        if (attr == NSLayoutAttributeWidth || attr == NSLayoutAttributeHeight) {
            terms.emplace_back(attr == NSLayoutAttributeWidth ? n.width : n.height, factor);
            return;
        }
        const bool horizontalAxis = horizontal(attr);
        terms.emplace_back(horizontalAxis ? n.xp : n.yp, factor);
        terms.emplace_back(horizontalAxis ? n.xn : n.yn, -factor);
        terms.emplace_back(horizontalAxis ? owner.xp : owner.yp, -factor);
        terms.emplace_back(horizontalAxis ? owner.xn : owner.yn, factor);
        switch (attr) {
        case NSLayoutAttributeRight:
        case NSLayoutAttributeTrailing:
            terms.emplace_back(n.width, factor);
            break;
        case NSLayoutAttributeBottom:
        case NSLayoutAttributeLastBaseline:
            terms.emplace_back(n.height, factor);
            break;
        case NSLayoutAttributeCenterX:
            terms.emplace_back(n.width, .5 * factor);
            break;
        case NSLayoutAttributeCenterY:
            terms.emplace_back(n.height, .5 * factor);
            break;
        }
    }
    double attributeOffset(const Node &n, NSInteger attr) const {
        if (n.guide) return 0;
        const NSEdgeInsets insets=n.alignmentInsets();
        // Insets/baseline offsets describe the frame in the parent's points;
        // scaling the view's own bounds must not scale its decoration twice.
        const Node &parent=nodes[n.parent];
        const double sx=parent.sx,sy=parent.sy;
        switch(attr) {
        case NSLayoutAttributeLeft:case NSLayoutAttributeLeading:return insets.left*sx;
        case NSLayoutAttributeRight:case NSLayoutAttributeTrailing:return -insets.right*sx;
        case NSLayoutAttributeTop:return insets.top*sy;
        case NSLayoutAttributeBottom:return -insets.bottom*sy;
        case NSLayoutAttributeWidth:return -(insets.left+insets.right)*sx;
        case NSLayoutAttributeHeight:return -(insets.top+insets.bottom)*sy;
        case NSLayoutAttributeCenterX:return (insets.left-insets.right)*sx*.5;
        case NSLayoutAttributeCenterY:return (insets.top-insets.bottom)*sy*.5;
        case NSLayoutAttributeFirstBaseline:
            return (insets.top+n.view.firstBaselineOffsetFromTop)*sy;
        case NSLayoutAttributeLastBaseline:
            return -(insets.bottom+n.view.lastBaselineOffsetFromBottom)*sy;
        }
        return 0;
    }
    void autoresizingAxis(Terms placement, size_t extent, size_t parentExtent,
                          double oldLeading, double oldExtent, double oldParentExtent,
                          unsigned flex, double priority, bool bottomUp=false) {
        // Use the same spring proportions as NSView's manual autoresizing, but
        // relate the child to the parent's solved size. A fixed frame snapshot
        // would otherwise undo the autoresizing performed while applying the
        // parent's new frame later in this layout pass.
        double parts[] = {oldLeading, oldExtent, oldParentExtent-oldLeading-oldExtent};
        double total=0;unsigned count=0;
        for(unsigned i=0;i<3;i++)if(flex&(1u<<i)) {
            total+=std::max(0.,parts[i]);count++;
        }
        auto weight=[&](unsigned i) {
            if(!(flex&(1u<<i)))return 0.;
            return total>0 ? std::max(0.,parts[i])/total : 1./count;
        };
        // No flexible Y parts leaves raw bottom-up origin/height unchanged.
        // The solver's top margin therefore absorbs the parent's whole delta.
        double leadingWeight=!flex && bottomUp ? 1 : weight(0),extentWeight=weight(1);
        placement.emplace_back(parentExtent,-leadingWeight);
        addBase({std::move(placement),0,oldLeading-leadingWeight*oldParentExtent,priority});
        addBase({{{extent,1},{parentExtent,-extentWeight}},0,
                    oldExtent-extentWeight*oldParentExtent,priority});
    }
    void base(bool fitting) {
        auto &root = nodes.front();
        addBase({x(root), 0, 0, 1000});
        addBase({y(root), 0, 0, 1000});
        NSWindow *window=root.view.window;
        bool windowRoot=window && window.contentView==root.view;
        // Public WindowSizeStayPut: higher-priority content may resize a window.
        // An untranslated content root can size independently of its window.
        bool freeRoot=windowRoot && !root.view.translatesAutoresizingMaskIntoConstraints;
        NSSize intrinsic=(windowRoot || fitting) ? root.intrinsicSize() : NSMakeSize(-1,-1);
        bool sized[2]={intrinsic.width>=0,intrinsic.height>=0};
        if(freeRoot && !fitting) {
            for(NSLayoutConstraint *c in explicitConstraints) {
                if (sized[0] && sized[1]) break;
                Equation equation;
                if(!makeEquation(c,equation))continue;
                double coefficients[2]={0,0};
                for(auto [variable,coefficient]:equation.terms) {
                    if(variable==root.width)coefficients[0]+=coefficient;
                    if(variable==root.height)coefficients[1]+=coefficient;
                }
                for(unsigned axis=0;axis<2;axis++)sized[axis]|=std::abs(coefficients[axis])>epsilon;
            }
            if([root.view isKindOfClass:NSStackView.class] && [(NSStackView *)root.view arrangedSubviews].count)
                sized[0]=sized[1]=true;
        }
        if (windowRoot && !freeRoot && !fitting && (window.styleMask & NSWindowStyleMaskTitled)) {
            NSRect visible = window.screen.visibleFrame;
            if (!NSIsEmptyRect(visible)) {
                NSSize available = [window contentRectForFrameRect:visible].size;
                // A ribbon's preferred width can negotiate a larger window.
                // Keep automatic growth on the display while respecting an
                // explicitly oversized frame or a required content minimum.
                addBase({{{root.width,1}},-1,std::max(root.w,(double)available.width),999});
                addBase({{{root.height,1}},-1,std::max(root.h,(double)available.height),999});
            }
        }
        for(unsigned axis=0;axis<2;axis++) {
            bool minimize=fitting || (freeRoot && sized[axis]);
            double stay=minimize ? 50. : windowRoot ? (freeRoot ? .01 : 500.) : 1000.;
            addBase({{{axis ? root.height : root.width,1}},0,
                        minimize ? 0 : axis ? root.h : root.w,stay});
        }
        for (size_t i = 0; i < nodes.size(); i++) {
            Node &n = nodes[i];
            if (!i && !fitting && !windowRoot)
                continue;
            if (i) {
                Node &p = nodes[n.parent];
                bool translated = !n.guide && (n.view == fixedContent ||
                    (!splitPanes[i] && n.view.translatesAutoresizingMaskIntoConstraints));
                double priority = translated ? 1000 : 0.01;
                Terms xx, yy;
                xx.reserve(5);
                yy.reserve(5);
                appendAttribute(xx, n, NSLayoutAttributeLeft, p, 1);
                appendAttribute(yy, n, NSLayoutAttributeTop, p, 1);
                unsigned mask=translated && p.view.autoresizesSubviews ? n.view.autoresizingMask : 0;
                unsigned vertical=(mask>>3)&7;
                // Nodes use top-down coordinates; unflipped views name their
                // flexible Y margins from the opposite (bottom-up) direction.
                if(!p.flipped)vertical=((vertical&1)<<2)|(vertical&2)|((vertical&4)>>2);
                autoresizingAxis(std::move(xx),n.width,p.width,n.x-p.x,n.w,p.w,mask&7,priority);
                autoresizingAxis(std::move(yy),n.height,p.height,n.y-p.y,n.h,p.h,vertical,priority,
                                 translated && !p.flipped);
            }
            NSSize want = i ? n.intrinsicSize() : intrinsic;
            NSEdgeInsets insets=n.alignmentInsets();
            const Node &parent=nodes[n.parent];
            double sizes[] = {want.width<0 ? -1 : (want.width+insets.left+insets.right)*parent.sx,
                              want.height<0 ? -1 : (want.height+insets.top+insets.bottom)*parent.sy};
            for (int axis = 0; axis < 2; axis++)
                if (sizes[axis] >= 0) {
                    Terms size = {{axis ? n.height : n.width, 1}};
                    addBase({size, -1, sizes[axis],
                                [n.view contentHuggingPriorityForOrientation:axis]});
                    addBase({size, 1, sizes[axis],
                                [n.view contentCompressionResistancePriorityForOrientation:axis]});
                }
        }
    }
    bool makeEquation(NSLayoutConstraint *c, Equation &out) {
        id a = c.firstItem, b = c.secondItem, owner = mine_layout_installed_owner(c);
        const auto first = indices.find(a), spaceIndex = indices.find(owner);
        if (first == indices.end() || spaceIndex == indices.end())
            return false;
        const auto &space = nodes[spaceIndex->second], &firstNode = nodes[first->second];
        const auto firstAttribute = c.firstAttribute;
        Terms lhs;
        lhs.reserve(b ? 10 : 5);
        appendAttribute(lhs, firstNode, firstAttribute, space, 1);
        double offset = attributeOffset(firstNode, firstAttribute);
        if (b) {
            const auto second = indices.find(b);
            if (second == indices.end()) return false;
            const auto &secondNode = nodes[second->second];
            const auto secondAttribute = c.secondAttribute;
            const double multiplier = c.multiplier;
            appendAttribute(lhs, secondNode, secondAttribute, space, -multiplier);
            offset -= multiplier * attributeOffset(secondNode, secondAttribute);
        }
        double scale = horizontal(firstAttribute) || firstAttribute == NSLayoutAttributeWidth
                           ? space.sx
                           : space.sy;
        out={std::move(lhs), (int)c.relation, c.constant*scale-offset, c.priority};
        return true;
    }
    void equation(NSLayoutConstraint *c, System &out) {
        Equation row;
        if(makeEquation(c,row))out.add(std::move(row));
    }
    void split(const Node &owner) {
        NSSplitView *view = (NSSplitView *)owner.view;
        const bool vertical = view.isVertical;
        const NSInteger start = vertical ? NSLayoutAttributeLeft : NSLayoutAttributeTop;
        const NSInteger end = vertical ? NSLayoutAttributeRight : NSLayoutAttributeBottom;
        const NSInteger crossStart = vertical ? NSLayoutAttributeTop : NSLayoutAttributeLeft;
        const NSInteger crossEnd = vertical ? NSLayoutAttributeBottom : NSLayoutAttributeRight;
        const double scale = vertical ? owner.sx : owner.sy;
        std::vector<size_t> panes;
        for (NSView *pane in view.arrangedSubviews) {
            auto it = indices.find(pane);
            if (it != indices.end() && splitPanes[it->second] && pane.superview == view)
                panes.push_back(it->second);
        }
        if (panes.empty()) return;
        if (!vertical && !owner.flipped)
            std::reverse(panes.begin(), panes.end());
        const double extent = vertical ? owner.initialBounds.size.width : owner.initialBounds.size.height;
        const double divider = panes.size() > 1
            ? std::min(view.dividerThickness, extent / (panes.size() - 1)) * scale : 0;
        auto edge = [&](const Node &pane, NSInteger a, const Node &other, NSInteger b, double gap = 0) {
            Terms terms;
            appendAttribute(terms, pane, a, owner, 1);
            appendAttribute(terms, other, b, owner, -1);
            addBase({std::move(terms), 0, gap, 1000});
        };
        const Node *previous = nullptr;
        NSArray *subviews = view.subviews;
        for (size_t index : panes) {
            const Node &pane = nodes[index];
            edge(pane, start, previous ? *previous : owner, previous ? end : start, previous ? divider : 0);
            edge(pane, crossStart, owner, crossStart);
            edge(pane, crossEnd, owner, crossEnd);
            NSUInteger subviewIndex = [subviews indexOfObjectIdenticalTo:pane.view];
            double hold = [view holdingPriorityForSubviewAtIndex:subviewIndex];
            addBase({{{vertical ? pane.width : pane.height, 1}}, 0,
                     vertical ? pane.w : pane.h, std::min(hold, 999.0)});
            previous = &pane;
        }
        edge(*previous, end, owner, end);
    }
    // Stack distributions use the very same frame variables as public constraints.
    // The softer placement priorities let an application's required constraints win.
    void stack(const Node &owner, NSStackView *stackView) {
        bool vertical = stackView.orientation == NSUserInterfaceLayoutOrientationVertical;
        NSInteger start = vertical ? NSLayoutAttributeTop : NSLayoutAttributeLeft;
        NSInteger finish = vertical ? NSLayoutAttributeBottom : NSLayoutAttributeRight;
        NSInteger size = vertical ? NSLayoutAttributeHeight : NSLayoutAttributeWidth;
        NSInteger center = vertical ? NSLayoutAttributeCenterY : NSLayoutAttributeCenterX;
        NSInteger crossStart = vertical ? NSLayoutAttributeLeft : NSLayoutAttributeTop;
        NSInteger crossEnd = vertical ? NSLayoutAttributeRight : NSLayoutAttributeBottom;
        NSInteger crossCenter = vertical ? NSLayoutAttributeCenterX : NSLayoutAttributeCenterY;
        const double along = vertical ? owner.sy : owner.sx,
                     across = vertical ? owner.sx : owner.sy;
        NSEdgeInsets pad = stackView.edgeInsets;
        double lead = (vertical ? pad.top : pad.left) * along,
               trail = (vertical ? pad.bottom : pad.right) * along;
        double cLead = (vertical ? pad.left : pad.top) * across,
               cTrail = (vertical ? pad.right : pad.bottom) * across;
        double spacing = stackView.spacing * along;
        auto dist = stackView.distribution;
        struct Expression { Terms terms;double offset; };
        auto term = [&](const Node &node, NSInteger a) {
            Expression result{{}, attributeOffset(node,a)};
            result.terms.reserve(5);
            appendAttribute(result.terms, node, a, owner, 1);
            return result;
        };
        auto delta = [&](const Node &a, NSInteger first, const Node &b, NSInteger second) {
            Expression t=term(a,first),other=term(b,second);
            accumulate(t.terms,other.terms,-1);t.offset-=other.offset;
            return t;
        };
        auto put = [&](Expression t, int relation, double rhs, double priority = 990) {
            addBase({std::move(t.terms),relation,rhs-t.offset,priority});
        };
        std::vector<const Node *> items;
        std::vector<int> gravity;
        for (int g = NSStackViewGravityLeading; g <= NSStackViewGravityTrailing; g++)
            for (NSView *v in [stackView viewsInGravity:g])
                if (indices.count(v) && !v.hidden && v.superview == stackView) {
                    items.push_back(&nodes[indices[v]]);
                    gravity.push_back(g);
                }
        if (items.empty())
            return;
        const NSInteger align = stackView.alignment == center ? crossCenter : stackView.alignment;
        for (const Node *n : items) {
            bool atStart = align == crossStart || (vertical && align == NSLayoutAttributeLeading);
            bool atEnd = align == crossEnd || (vertical && align == NSLayoutAttributeTrailing) ||
                         (!vertical && align == NSLayoutAttributeLastBaseline);
            put(delta(*n, crossStart, owner, crossStart), atStart || !align ? 0 : 1, cLead);
            put(delta(*n, crossEnd, owner, crossEnd), atEnd || !align ? 0 : -1, -cTrail);
            if (!atStart && !atEnd && align)
                put(delta(*n, crossCenter, owner, crossCenter), 0, (cLead - cTrail) / 2);
            const NSSize intrinsic = n->intrinsicSize();
            if (align == crossCenter && (vertical ? intrinsic.width : intrinsic.height) < 0) {
                // A centered container without an intrinsic size takes the available cross space.
                put(delta(*n, crossStart, owner, crossStart), 0, cLead, 750);
                put(delta(*n, crossEnd, owner, crossEnd), 0, -cTrail, 750);
            }
        }
        if (dist == NSStackViewDistributionGravityAreas) {
            bool fillsCenter = false;
            if (vertical) {
                for (size_t i = 0; i < items.size(); ++i) {
                    if (gravity[i] == NSStackViewGravityCenter && items[i]->intrinsicSize().height < 0 &&
                        [items[i]->view contentHuggingPriorityForOrientation:NSLayoutConstraintOrientationVertical] <= 250) {
                        fillsCenter = true;
                        break;
                    }
                }
            }
            for (size_t i = 0; i < items.size();) {
                size_t j = i + 1;
                while (j < items.size() && gravity[j] == gravity[i])
                    j++;
                const bool stretches = fillsCenter && gravity[i] == NSStackViewGravityCenter;
                for (size_t k = i + 1; k < j; k++)
                    put(delta(*items[k], start, *items[k - 1], finish), 0, spacing);
                if (gravity[i] == NSStackViewGravityLeading || (stretches && i == 0))
                    put(delta(*items[i], start, owner, start), 0, lead);
                if (gravity[i] == NSStackViewGravityTrailing || (stretches && j == items.size()))
                    put(delta(*items[j - 1], finish, owner, finish), 0, -trail);
                if (gravity[i] == NSStackViewGravityCenter && !stretches) {
                    Expression mid=delta(*items[i],start,owner,center);
                    Expression end=delta(*items[j-1],finish,owner,center);
                    accumulate(mid.terms,end.terms,1);mid.offset+=end.offset;
                    put(mid, 0, lead - trail);
                }
                if (i) {
                    bool fillGap = fillsCenter && (stretches || gravity[i - 1] == NSStackViewGravityCenter);
                    Expression gap = delta(*items[i], start, *items[i - 1], finish);
                    put(gap, fillGap ? 0 : 1, spacing);
                    // Allow an intrinsically sized group to hug its contents. A flexible
                    // group can absorb the spare space before the frame stays take effect.
                    if (!fillGap) put(gap, 0, spacing, 249.5);
                }
                i = j;
            }
            return;
        }
        put(delta(*items.front(), start, owner, start), 0, lead);
        put(delta(*items.back(), finish, owner, finish), 0, -trail);
        auto ideal = [&](const Node &n) {
            NSSize s = n.intrinsicSize();
            double v = vertical ? s.height : s.width;
            return v > 0 ? v : vertical ? n.h : n.w;
        };
        for (size_t i = 1; i < items.size(); i++) {
            Expression gap=delta(*items[i],start,*items[i-1],finish);
            bool flexible = dist == NSStackViewDistributionEqualSpacing ||
                            dist == NSStackViewDistributionEqualCentering;
            put(gap, flexible ? 1 : 0, spacing);
            if (flexible && i > 1) {
                Expression difference = dist == NSStackViewDistributionEqualCentering
                                       ? delta(*items[i], center, *items[i - 1], center)
                                       : gap;
                Expression first = dist == NSStackViewDistributionEqualCentering
                                  ? delta(*items[1], center, *items[0], center)
                                  : delta(*items[1], start, *items[0], finish);
                accumulate(difference.terms,first.terms,-1);difference.offset-=first.offset;
                put(difference, 0, 0, 950);
            }
            if (dist == NSStackViewDistributionFillEqually ||
                dist == NSStackViewDistributionFillProportionally) {
                double ratio =
                    dist == NSStackViewDistributionFillProportionally && ideal(*items[0]) > 0
                        ? ideal(*items[i]) / ideal(*items[0])
                        : 1;
                Expression t=term(*items[i],size),first=term(*items[0],size);
                accumulate(t.terms,first.terms,-ratio);t.offset-=first.offset*ratio;
                put(t, 0, 0, 950);
            }
        }
    }
    NSSize solve(bool fitting) {
        auto buildBase = [&] {
            base(fitting);
            for (size_t index : constrainedSplits) split(nodes[index]);
            if (hasStack)
                for (const auto &n : nodes)
                    if (n.view != excludedContent && [n.view isKindOfClass:NSStackView.class])
                        stack(n, (NSStackView *)n.view);
        };
        // Frame variables are allocated in collect(). Base rows also allocate
        // soft-error variables. Preserve just the empty frame-variable system
        // in case required constraints conflict.
        const System frameVariables = system;
        buildBase();
        System all = std::move(system);
        for (NSLayoutConstraint *c in explicitConstraints)
            equation(c, all);
        Row values;
        // A control can invalidate layout while all its measured sizes, priorities
        // and constraints stay equal. Reuse the feasible solution for that root.
        auto *layout = fitting ? nullptr : layoutInfo(nodes.front().view, YES);
        bool cached = false;
        if (layout && layout->lastSolution) {
            auto &recent = layout->lastSolution->recent;
            auto previous = std::find_if(recent.begin(), recent.end(),
                [&](const auto &entry) { return entry.equations == all; });
            if (previous != recent.end()) {
                values = previous->values;
                std::rotate(previous, previous + 1, recent.end());
                cached = true;
            }
        }
        if (!cached && !all.solve(values)) {
            /* Retain earlier feasible required equations, including generated
             * rows. A required intrinsic minimum can conflict with a required
             * autoresizing frame before any explicit constraint is added. */
            system = frameVariables;
            buildBase();
            System accepted = std::move(system);
            System required = accepted.requiredOnly();
            // Feasibility is monotone when adding required equations. Accept a
            // whole feasible range in one solve, splitting only conflicting
            // ranges. Left-first traversal preserves the original break order.
            auto acceptRange = [&](auto &&visit, const std::vector<Equation> &rows,
                                   size_t begin, size_t end) -> size_t {
                if (begin == end) return 0;
                System attempt = required;
                bool hasRequired = false;
                for (size_t i=begin; i<end; ++i) {
                    if (rows[i].priority >= 1000) {
                        attempt.add(rows[i]);
                        hasRequired = true;
                    }
                }
                Row unused;
                if (!hasRequired || attempt.solve(unused)) {
                    if (hasRequired) required = std::move(attempt);
                    for (size_t i=begin; i<end; ++i) accepted.add(rows[i]);
                    return 0;
                }
                if (end-begin == 1) return 1;
                size_t middle = begin+(end-begin)/2;
                size_t broken = visit(visit,rows,begin,middle);
                return broken+visit(visit,rows,middle,end);
            };
            Row unused;
            if (!required.solve(unused)) {
                // Keep the usual base-feasible recovery path. Reconstruct
                // individual generated equations only for a conflicting base;
                // both halves of an equality must be accepted or broken together.
                std::vector<Equation> rows;
                system = frameVariables;
                baseRows = &rows;
                buildBase();
                baseRows = nullptr;
                accepted = frameVariables;
                required = frameVariables;
                size_t broken = acceptRange(acceptRange, rows, 0, rows.size());
                if (broken && std::getenv("MINE_TRACE_LAYOUT"))
                    fprintf(stderr, "mine: layout broke %zu conflicting generated equations for %s\n",
                            broken, class_getName(object_getClass(nodes.front().view)));
            }
            std::vector<Equation> rows;
            for (NSLayoutConstraint *c in explicitConstraints) {
                Equation row;
                if (makeEquation(c, row)) rows.push_back(std::move(row));
            }
            acceptRange(acceptRange, rows, 0, rows.size());
            if (!accepted.solve(values))
                mineRaise(NSInternalInconsistencyException, @"Layout has no feasible frame");
        }
        if (layout && !cached) {
            if (!layout->lastSolution) layout->lastSolution = new MineLayoutSolution;
            auto &recent = layout->lastSolution->recent;
            if (recent.size() == 12) recent.erase(recent.begin());
            recent.push_back({std::move(all), values});
        }
        auto tidy = [](double n) { return std::floor(n * 1e7 + .5) / 1e7; };
        if (!fitting) {
            Node &root=nodes.front();
            NSWindow *window=root.view.window;
            if (window && window.contentView==root.view) {
                NSSize wanted=NSMakeSize(tidy(values[root.width]),tidy(values[root.height]));
                NSRect before=root.view.frame;
                if (std::abs(wanted.width-root.w)>1e-7 || std::abs(wanted.height-root.h)>1e-7) {
                    if (root.view.translatesAutoresizingMaskIntoConstraints) {
                        NSRect old=window.frame;
                        NSRect next=[window frameRectForContentRect:(NSRect){NSZeroPoint,wanted}];
                        next.origin=NSMakePoint(old.origin.x,NSMaxY(old)-next.size.height);
                        [window setFrame:next display:NO];
                    } else {
                        before.size=wanted;root.view.frame=before;
                    }
                }
            }
        }
        if (!fitting)
            for (size_t i = 1; i < nodes.size(); i++) {
                auto &n = nodes[i];
                auto &p = nodes[n.parent];
                // Translated frames feed the solver, while their containers
                // apply autoresizing and can set newer frames during a resize.
                if (!n.guide && n.view.translatesAutoresizingMaskIntoConstraints && !splitPanes[i])
                    continue;
                double w = values[n.width] / p.sx, h = values[n.height] / p.sy;
                NSRect b = p.view.bounds;
                double left = (values[n.xp] - values[n.xn] - values[p.xp] + values[p.xn]) / p.sx;
                double top = (values[n.yp] - values[n.yn] - values[p.yp] + values[p.yn]) / p.sy;
                NSRect frame =
                    NSMakeRect(tidy(NSMinX(b) + left),
                               tidy(p.view.isFlipped ? NSMinY(b) + top : NSMaxY(b) - top - h),
                               tidy(w), tidy(h));
                if (n.guide) {
                    [n.guide mineSetFrame:frame];
                    continue;
                }
                NSRect before=n.view.frame;
                // Match the solver's 1e-7 coordinate quantization. Resizing a
                // parent can introduce sub-ULP differences in child frames;
                // writing them back must not restart container layout forever.
                if (std::abs(frame.origin.x-before.origin.x)>1e-7 ||
                    std::abs(frame.origin.y-before.origin.y)>1e-7 ||
                    std::abs(frame.size.width-before.size.width)>1e-7 ||
                    std::abs(frame.size.height-before.size.height)>1e-7) {
                    [n.view setFrame:frame];
                }
            }
        return NSMakeSize(tidy(values[nodes[0].width]), tidy(values[nodes[0].height]));
    }
};
// Consume only the work pending at the start of this pass. Invalidations from
// frame setters and layout callbacks must survive for a subsequent pass.
void consumeLayoutInvalidations(NSView *view, NSView *excluded) {
    auto *info = layoutInfo(view, NO);
    if (info)
        info->dirty = NO;
    for (NSView *child in view.subviews)
        if (child != excluded)
            consumeLayoutInvalidations(child, excluded);
}
void finishLayout(NSView *view, NSView *excluded, bool trace) {
    auto *info = layoutInfo(view, YES);
    NSViewController *controller = nil;
    if (info->needsLayout) {
        info->needsLayout = NO;
        controller = [view mineOwnerController];
        @try {
            uint64_t start = trace ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
            [controller viewWillLayout];
            [view layout];
            if (trace) {
                double elapsed = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6;
                if (elapsed >= 12)
                    fprintf(stderr, "mine: layout callback view=%s ms=%.3f\n",
                            object_getClassName(view), elapsed);
            }
        } @catch (id exception) {
            info->needsLayout = YES;
            @throw;
        }
    }
    for (NSView *child in view.subviews)
        if (child != excluded && child.superview == view)
            finishLayout(child, excluded, trace);
    [controller viewDidLayout];
}
} // namespace

@implementation NSView (NSConstraintBasedLayout)
#define ANCHOR(method, cls, attr)                                                                  \
    -(cls *)method {                                                                               \
        return (cls *)anchor(self, layoutInfo(self, YES)->anchors, attr);                           \
    }
ANCHOR(leftAnchor, NSLayoutXAxisAnchor, 1)
ANCHOR(rightAnchor, NSLayoutXAxisAnchor, 2)
ANCHOR(leadingAnchor, NSLayoutXAxisAnchor, 5)
    ANCHOR(trailingAnchor, NSLayoutXAxisAnchor, 6) ANCHOR(centerXAnchor, NSLayoutXAxisAnchor, 9)
        ANCHOR(topAnchor, NSLayoutYAxisAnchor, 3) ANCHOR(bottomAnchor, NSLayoutYAxisAnchor, 4)
            ANCHOR(centerYAnchor, NSLayoutYAxisAnchor, 10)
                ANCHOR(firstBaselineAnchor, NSLayoutYAxisAnchor, 12)
                    ANCHOR(lastBaselineAnchor, NSLayoutYAxisAnchor, 11)
                        ANCHOR(widthAnchor, NSLayoutDimension, 7)
                            ANCHOR(heightAnchor, NSLayoutDimension, 8) -
    (BOOL)translatesAutoresizingMaskIntoConstraints {
    auto *info = layoutInfo(self, NO);
    return info ? info->translates : YES;
}
- (void)setTranslatesAutoresizingMaskIntoConstraints:(BOOL)b {
    if (self.translatesAutoresizingMaskIntoConstraints == b)
        return;
    layoutInfo(self, YES)->translates = b;
    self.needsLayout = YES;
}
- (NSArray *)constraints {
    auto *s = layoutInfo(self, NO);
    return s ? [[s->constraints copy] autorelease] : @[];
}
- (NSArray<NSLayoutGuide *> *)layoutGuides {
    auto *info = layoutInfo(self, NO);
    return info && info->guides ? [[info->guides copy] autorelease] : @[];
}
- (void)addLayoutGuide:(NSLayoutGuide *)guide {
    if (![guide isKindOfClass:NSLayoutGuide.class])
        mineRaise(NSInvalidArgumentException, @"Invalid layout guide");
    if (guide.owningView == self) return;
    [guide retain];
    @try {
        [guide.owningView removeLayoutGuide:guide];
        auto *info = layoutInfo(self, YES);
        if (!info->guides) info->guides = [NSMutableArray new];
        [info->guides addObject:guide];
        guide.owningView = self;
        self.needsLayout = YES;
    } @finally {
        [guide release];
    }
}
- (void)removeLayoutGuide:(NSLayoutGuide *)guide {
    auto *info = layoutInfo(self, NO);
    if (!info || !guide || guide.owningView != self) return;
    for (NSView *ancestor = self; ancestor; ancestor = ancestor.superview) {
        for (NSLayoutConstraint *constraint in ancestor.constraints) {
            if (constraint.firstItem == guide || constraint.secondItem == guide)
                [ancestor removeConstraint:constraint];
        }
    }
    guide.owningView = nil;
    [guide mineSetFrame:NSZeroRect];
    [info->guides removeObjectIdenticalTo:guide];
    self.needsLayout = YES;
}
- (void)addConstraint:(NSLayoutConstraint *)c {
    if (!c || ![itemView(c.firstItem) isDescendantOf:self] ||
        (c.secondItem && ![itemView(c.secondItem) isDescendantOf:self]))
        mineRaise(NSInvalidArgumentException,
                  @"Constraint must be installed on an ancestor of both views");
    if (mine_layout_installed_owner(c) == self)
        return;
    if (mine_layout_installed_owner(c))
        mineRaise(NSInvalidArgumentException, @"Constraint already has an owner");
    [layoutInfo(self, YES)->constraints addObject:c];
    mine_layout_set_installed_owner(c,self);
    self.needsLayout = YES;
}
- (void)removeConstraint:(NSLayoutConstraint *)c {
    if (c && mine_layout_installed_owner(c) == self) {
        mine_layout_set_installed_owner(c,nil);
        [layoutInfo(self, YES)->constraints removeObjectIdenticalTo:c];
        self.needsLayout = YES;
    }
}
- (void)addConstraints:(NSArray *)list {
    for (NSLayoutConstraint *c in list)
        [self addConstraint:c];
}
- (void)removeConstraints:(NSArray *)list {
    for (NSLayoutConstraint *c in list)
        [self removeConstraint:c];
}
- (BOOL)needsLayout {
    auto *s = layoutInfo(self, NO);
    return s && (s->dirty || s->needsLayout);
}
- (void)setNeedsLayout:(BOOL)value {
    if (!value) {
        auto *s = layoutInfo(self, NO);
        if (s)
            s->dirty = s->needsLayout = NO;
        return;
    }
    layoutInfo(self, YES)->needsLayout = YES;
    for (NSView *v = self; v; v = v.superview)
        layoutInfo(v, YES)->dirty = YES;
    [self.window mineInvalidateView:self rect:self.bounds];
}
- (BOOL)needsUpdateConstraints {
    auto *s = layoutInfo(self, NO);
    return s && s->needsUpdate;
}
- (void)setNeedsUpdateConstraints:(BOOL)b {
    layoutInfo(self, YES)->needsUpdate = b;
    if (b)
        self.needsLayout = YES;
}
- (NSSize)intrinsicContentSize {
    return NSMakeSize(-1, -1);
}
- (void)invalidateIntrinsicContentSize {
    self.needsLayout = YES;
}
- (float)contentHuggingPriorityForOrientation:(NSInteger)o {
    return layoutInfo(self, YES)->hugging[o != 0];
}
- (float)contentCompressionResistancePriorityForOrientation:(NSInteger)o {
    return layoutInfo(self, YES)->compression[o != 0];
}
- (void)setContentHuggingPriority:(float)p forOrientation:(NSInteger)o {
    auto &priority = layoutInfo(self, YES)->hugging[o != 0];
    if (priority == p)
        return;
    priority = p;
    self.needsLayout = YES;
}
- (void)setContentCompressionResistancePriority:(float)p forOrientation:(NSInteger)o {
    auto &priority = layoutInfo(self, YES)->compression[o != 0];
    if (priority == p)
        return;
    priority = p;
    self.needsLayout = YES;
}
- (void)updateConstraints {
}
- (void)updateConstraintsForSubtreeIfNeeded {
    for (NSView *child in self.subviews)
        [child updateConstraintsForSubtreeIfNeeded];
    if (self.needsUpdateConstraints) {
        layoutInfo(self, YES)->needsUpdate = NO;
        [[self mineOwnerController] updateViewConstraints];
        [self updateConstraints];
    }
}
- (void)layout {
}
- (void)layoutSubtreeIfNeeded {
    [self mineLayoutSubtreeBeforeDeadline:0];
}
- (BOOL)mineLayoutSubtreeBeforeDeadline:(uint64_t)deadline {
    NSView *content = self.window.contentView;
    NSView *root = self;
    while (root != content && root.superview)
        root = root.superview;
    // Content negotiates its dimensions with the window in its own pass. The
    // frame also owns constraints spanning the content and the window chrome.
    NSView *fixedContent = content.superview == root ? content : nil;
    auto *s = layoutInfo(root, NO);
    if (!s || s->solving || !s->dirty)
        return NO;
    s->solving = YES;
    const bool trace = std::getenv("MINE_TRACE_LAYOUT_PERF") != nullptr;
    @try {
        // Containers such as NSSplitView resize their panes during -layout.
        // Resolve descendants against those new bounds before returning to drawing.
        // A misbehaving custom -layout must not keep the event loop here forever.
        for (unsigned pass = 0; pass < 8; ++pass) {
            uint64_t start = trace ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
            NSView *excluded = fixedContent;
            if (fixedContent) {
                for (NSLayoutConstraint *constraint in s->constraints) {
                    // Chrome can reference the content boundary without
                    // repeating layout of the controls inside it.
                    if ([parentLayoutItem(constraint.firstItem) isDescendantOf:fixedContent] ||
                        [parentLayoutItem(constraint.secondItem) isDescendantOf:fixedContent]) {
                        excluded = nil;
                        break;
                    }
                }
            }
            consumeLayoutInvalidations(root, excluded);
            [root updateConstraintsForSubtreeIfNeeded];
            Problem problem;
            problem.fixedContent = fixedContent;
            problem.excludedContent = excluded;
            problem.collect(root, 0);
            if (problem.explicitConstraints.count || problem.hasStack || !problem.constrainedSplits.empty())
                problem.solve(false);
            uint64_t solved = trace ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0;
            finishLayout(root, excluded, trace);
            if (trace) {
                uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                if (end - start >= 5000000)
                    fprintf(stderr, "mine: layout root=%s nodes=%zu constraints=%lu pass=%u solve-ms=%.3f callbacks-ms=%.3f dirty=%d\n",
                            class_getName(object_getClass(root)), problem.nodes.size(),
                            (unsigned long)problem.explicitConstraints.count, pass + 1,
                            (solved - start) / 1e6, (end - solved) / 1e6, s->dirty);
            }
            if (!s->dirty || (deadline && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= deadline))
                break;
        }
    } @catch (id exception) {
        s->dirty = YES;
        @throw;
    } @finally {
        s->solving = NO;
    }
    return s->dirty;
}
- (NSSize)fittingSize {
    [self updateConstraintsForSubtreeIfNeeded];
    Problem p;
    p.collect(self, 0);
    return p.solve(true);
}
@end

@implementation NSWindow (MineConstraintWindowLayout)
- (void)updateConstraintsIfNeeded { [self.contentView updateConstraintsForSubtreeIfNeeded]; }
- (void)layoutIfNeeded {
    [self mineLayoutWindowChrome];
    [self.contentView layoutSubtreeIfNeeded];
    [self mineLayoutChromeConstraints];
}
@end
