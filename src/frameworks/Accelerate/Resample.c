/* SPDX-License-Identifier: MIT */
#include <Accelerate/vImage.h>
#include <limits.h>
#include <math.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <mine/half.h>

vImage_Error vImageBuffer_Init(vImage_Buffer *buffer,vImagePixelCount height,vImagePixelCount width,
                               uint32_t bits,vImage_Flags flags)
{
    const size_t alignment=16;
    if (!buffer) return kvImageNullPointerArgument;
    if (flags & ~kvImageNoAllocate) return kvImageUnknownFlagsBit;
    if (!bits || !width || !height || width>(SIZE_MAX-7)/bits) return kvImageInvalidParameter;
    size_t bytes=(width*bits+7)/8;
    if (bytes>SIZE_MAX-alignment+1) return kvImageInvalidParameter;
    size_t row=(bytes+alignment-1)&~(alignment-1);
    if (height>SIZE_MAX/row) return kvImageInvalidParameter;
    if (flags & kvImageNoAllocate) {
        buffer->height=height;buffer->width=width;buffer->rowBytes=row;
        return (vImage_Error)alignment;
    }
    void *memory=NULL;
    if (posix_memalign(&memory,alignment,row*height)!=0) return kvImageMemoryAllocationError;
    *buffer=(vImage_Buffer){memory,height,width,row};
    return kvImageNoError;
}

static vImage_Error bufferExtent(const vImage_Buffer *buffer,size_t element,size_t *extent)
{
    if (!buffer || !buffer->data) return kvImageNullPointerArgument;
    if (!buffer->width || !buffer->height || buffer->width>SIZE_MAX/element) return kvImageInvalidParameter;
    size_t row=buffer->width*element;
    if (buffer->rowBytes<row || buffer->height-1>(SIZE_MAX-row)/buffer->rowBytes) return kvImageInvalidRowBytes;
    *extent=(buffer->height-1)*buffer->rowBytes+row;
    return kvImageNoError;
}

static bool overlap(const vImage_Buffer *src,size_t srcBytes,const vImage_Buffer *dst,size_t dstBytes)
{
    uintptr_t a=(uintptr_t)src->data,b=(uintptr_t)dst->data;
    return a<=b?b-a<srcBytes:a-b<dstBytes;
}

vImage_Error vImageCopyBuffer(const vImage_Buffer *src,const vImage_Buffer *dst,size_t element,vImage_Flags flags)
{
    if (flags & ~(kvImageDoNotTile|kvImageGetTempBufferSize)) return kvImageUnknownFlagsBit;
    if (flags & kvImageGetTempBufferSize) return kvImageNoError;
    if (!src || !dst) return kvImageNullPointerArgument;
    if (!element) return kvImageInvalidParameter;
    if (src->width!=dst->width || src->height!=dst->height) return kvImageBufferSizeMismatch;
    size_t srcBytes,dstBytes;
    vImage_Error status=bufferExtent(src,element,&srcBytes);
    if (!status) status=bufferExtent(dst,element,&dstBytes);
    if (status) return status;
    if (src->data==dst->data && src->rowBytes==dst->rowBytes) return kvImageNoError;
    if (overlap(src,srcBytes,dst,dstBytes)) return kvImageOutOfPlaceOperationRequired;
    size_t row=src->width*element;
    if (row==src->rowBytes && row==dst->rowBytes) memcpy(dst->data,src->data,srcBytes);
    else for (size_t y=0;y<src->height;++y)
        memcpy((char *)dst->data+y*dst->rowBytes,(const char *)src->data+y*src->rowBytes,row);
    return kvImageNoError;
}

typedef struct { size_t low,high;float blend; } LinearSample;
static LinearSample linearSample(size_t position,size_t input,size_t output)
{
    double point=((double)position+.5)*(double)input/(double)output-.5;
    if (point<=0) return (LinearSample){0,0,0};
    size_t low=(size_t)point;
    if (low>=input-1) return (LinearSample){input-1,input-1,0};
    return (LinearSample){low,low+1,(float)(point-low)};
}

static inline float pixelAt(const unsigned char *row,size_t sample,unsigned storage)
{
    if (!storage) return row[sample];
    if (storage==2) { uint16_t value; memcpy(&value,row+2*sample,2); return value; }
    float value;
    memcpy(&value,row+sample*sizeof(value),sizeof(value));
    return value;
}

static inline void putPixel(unsigned char *row,size_t sample,unsigned storage,float value)
{
    if (storage==2) {
        uint16_t result=value<=0?0:value>=65535?65535:(uint16_t)(value+.5f);
        memcpy(row+2*sample,&result,2);
    }
    else if (storage) memcpy(row+sample*sizeof(value),&value,sizeof(value));
    else row[sample]=value<=0?0:value>=255?255:(unsigned char)(value+.5f);
}

static void scaleLinear(const vImage_Buffer *src,const vImage_Buffer *dst,unsigned channels,unsigned storage,
                        LinearSample *horizontal)
{
    for (size_t x=0;x<dst->width;++x) horizontal[x]=linearSample(x,src->width,dst->width);
    for (size_t y=0;y<dst->height;++y) {
        LinearSample v=linearSample(y,src->height,dst->height);
        const unsigned char *a=(const unsigned char *)src->data+v.low*src->rowBytes;
        const unsigned char *b=(const unsigned char *)src->data+v.high*src->rowBytes;
        unsigned char *out=(unsigned char *)dst->data+y*dst->rowBytes;
        for (size_t x=0;x<dst->width;++x) {
            LinearSample h=horizontal[x];
            for (unsigned c=0;c<channels;++c) {
                size_t low=h.low*channels+c,high=h.high*channels+c;
                float top=(1-h.blend)*pixelAt(a,low,storage)+h.blend*pixelAt(a,high,storage);
                float bottom=(1-h.blend)*pixelAt(b,low,storage)+h.blend*pixelAt(b,high,storage);
                putPixel(out,x*channels+c,storage,(1-v.blend)*top+v.blend*bottom);
            }
        }
    }
}

typedef struct { size_t first,last;double center,scale; } LanczosSample;
static LanczosSample lanczosSample(size_t position,size_t input,size_t output)
{
    double ratio=(double)input/(double)output;
    double center=((double)position+.5)*ratio-.5,scale=fmax(1,ratio),radius=5*scale;
    return (LanczosSample){(size_t)fmax(0,ceil(center-radius)),
                           (size_t)fmin(input-1,floor(center+radius)),center,scale};
}

static float lanczosWindow(double point,unsigned radius)
{
    if (fabs(point)>=radius) return 0;
    if (fabs(point)<1e-8) return 1;
    double angle=3.14159265358979323846*point;
    double window=angle/radius;
    return (float)((sin(angle)/angle)*(sin(window)/window));
}

static void scaleLanczos(const vImage_Buffer *src,const vImage_Buffer *dst,unsigned channels,unsigned storage,
                         float *middle)
{
    size_t row=dst->width*channels;
    float *values=middle+src->height*row,*weights=values+row;
    for (size_t x=0;x<dst->width;++x) {
        LanczosSample span=lanczosSample(x,src->width,dst->width);
        double total=0;
        for (size_t n=span.first;n<=span.last;++n) {
            weights[n-span.first]=lanczosWindow((n-span.center)/span.scale,5);
            total+=weights[n-span.first];
        }
        for (size_t y=0;y<src->height;++y) {
            const unsigned char *input=(const unsigned char *)src->data+y*src->rowBytes;
            float *out=middle+y*row+x*channels;
            for (unsigned c=0;c<channels;++c) out[c]=0;
            for (size_t n=span.first;n<=span.last;++n) {
                float weight=weights[n-span.first];
                for (unsigned c=0;c<channels;++c) out[c]+=weight*pixelAt(input,n*channels+c,storage);
            }
            for (unsigned c=0;c<channels;++c) out[c]/=(float)total;
        }
    }
    for (size_t y=0;y<dst->height;++y) {
        LanczosSample span=lanczosSample(y,src->height,dst->height);
        memset(values,0,row*sizeof(*values));
        double total=0;
        for (size_t n=span.first;n<=span.last;++n) {
            float weight=lanczosWindow((n-span.center)/span.scale,5);
            const float *input=middle+n*row;
            for (size_t x=0;x<row;++x) values[x]+=weight*input[x];
            total+=weight;
        }
        unsigned char *out=(unsigned char *)dst->data+y*dst->rowBytes;
        for (size_t x=0;x<row;++x) putPixel(out,x,storage,values[x]/(float)total);
    }
}

static vImage_Error scale(const vImage_Buffer *src,const vImage_Buffer *dst,void *temp,vImage_Flags flags,
                          unsigned channels,unsigned storage)
{
    const vImage_Flags supported=kvImageDoNotTile|kvImageHighQualityResampling|kvImageGetTempBufferSize|kvImageLeaveAlphaUnchanged;
    if (flags & ~supported) return kvImageUnknownFlagsBit;
    if (!src || !dst) return kvImageNullPointerArgument;
    if (!src->width || !src->height || !dst->width || !dst->height || src->width>INT_MAX || src->height>INT_MAX ||
        dst->width>INT_MAX || dst->height>INT_MAX) return kvImageInvalidParameter;
    bool same=src->width==dst->width && src->height==dst->height;
    bool quality=(flags & kvImageHighQualityResampling)!=0;
    size_t row=dst->width*channels*sizeof(float);
    size_t weightBytes=src->width*sizeof(float);
    if (quality && src->height+1>((size_t)LONG_MAX-weightBytes)/row) return kvImageInvalidParameter;
    size_t bytes=same?0:quality?(src->height+1)*row+weightBytes:dst->width*sizeof(LinearSample);
    if (flags & kvImageGetTempBufferSize) return (vImage_Error)bytes;
    size_t element=channels*(storage==2 ? sizeof(uint16_t) : storage ? sizeof(float) : 1);
    if (same) return vImageCopyBuffer(src,dst,element,kvImageNoFlags);
    size_t srcBytes,dstBytes;
    vImage_Error status=bufferExtent(src,element,&srcBytes);
    if (!status) status=bufferExtent(dst,element,&dstBytes);
    if (status) return status;
    if (overlap(src,srcBytes,dst,dstBytes)) return kvImageOutOfPlaceOperationRequired;
    void *working=temp?temp:malloc(bytes);
    if (!working) return kvImageMemoryAllocationError;
    if (quality) scaleLanczos(src,dst,channels,storage,working);
    else scaleLinear(src,dst,channels,storage,working);
    if (!temp) free(working);
    return kvImageNoError;
}

vImage_Error vImageScale_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImage_Flags flags)
{ return scale(s,d,temp,flags,4,false); }
vImage_Error vImageScale_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImage_Flags flags)
{ return scale(s,d,temp,flags,1,false); }
vImage_Error vImageScale_PlanarF(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImage_Flags flags)
{ return scale(s,d,temp,flags,1,true); }

vImage_Error vImageScale_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImage_Flags flags)
{ return scale(s,d,temp,flags,1,2); }

static vImage_Error convertChannels(const void *const *inputs, void *const *outputs,
    const vImage_Buffer *planes[], unsigned count, size_t stride, vImagePixelCount width,
    vImagePixelCount height, size_t rowBytes, size_t element, vImage_Flags flags)
{
    if (flags & ~kvImageDoNotTile) return kvImageUnknownFlagsBit;
    if ((!inputs && !outputs) || !planes) return kvImageNullPointerArgument;
    if (!width || !height || !count || stride < element) return kvImageInvalidParameter;
    if (width-1>(SIZE_MAX-element)/stride) return kvImageInvalidRowBytes;
    size_t activeBytes=(width-1)*stride+element;
    if (rowBytes<activeBytes || height-1>(SIZE_MAX-activeBytes)/rowBytes) return kvImageInvalidRowBytes;
    size_t packedBytes=(height-1)*rowBytes+activeBytes;
    for (unsigned channel=0;channel<count;++channel) {
        if (!(inputs ? inputs[channel] : outputs[channel]) || !planes[channel] || !planes[channel]->data)
            return kvImageNullPointerArgument;
        if (planes[channel]->width!=width || planes[channel]->height!=height) return kvImageBufferSizeMismatch;
    }
    for (unsigned channel=0;channel<count;++channel) {
        size_t planeBytes;
        vImage_Error status=bufferExtent(planes[channel],element,&planeBytes);
        if (status) return status;
        for (unsigned other=0;other<count;++other) {
            vImage_Buffer packed={inputs ? (void *)inputs[other] : outputs[other],height,width,rowBytes};
            if (overlap(&packed,packedBytes,planes[channel],planeBytes))
                return kvImageOutOfPlaceOperationRequired;
        }
    }
    for (unsigned channel=0;channel<count;++channel) {
        for (size_t y=0;y<height;++y) {
            Pixel_8 *plane=(Pixel_8 *)planes[channel]->data+y*planes[channel]->rowBytes;
            const Pixel_8 *src=inputs ? (const Pixel_8 *)inputs[channel]+y*rowBytes : plane;
            Pixel_8 *dst=inputs ? plane : (Pixel_8 *)outputs[channel]+y*rowBytes;
            if (stride==element) memcpy(dst,src,width*element);
            else {
                const size_t srcStep=inputs ? stride : element, dstStep=inputs ? element : stride;
                for (size_t x=0;x<width;++x) memcpy(dst+x*dstStep,src+x*srcStep,element);
            }
        }
    }
    return kvImageNoError;
}

vImage_Error vImageConvert_ChunkyToPlanar8(const void *channels[],const vImage_Buffer *planes[],
    unsigned count,size_t stride,vImagePixelCount width,vImagePixelCount height,size_t rowBytes,vImage_Flags flags)
{ return convertChannels(channels,NULL,planes,count,stride,width,height,rowBytes,1,flags); }
vImage_Error vImageConvert_PlanarToChunky8(const vImage_Buffer *planes[],void *channels[],
    unsigned count,size_t stride,vImagePixelCount width,vImagePixelCount height,size_t rowBytes,vImage_Flags flags)
{ return convertChannels(NULL,channels,planes,count,stride,width,height,rowBytes,1,flags); }
vImage_Error vImageConvert_ChunkyToPlanarF(const void *channels[],const vImage_Buffer *planes[],
    unsigned count,size_t stride,vImagePixelCount width,vImagePixelCount height,size_t rowBytes,vImage_Flags flags)
{ return convertChannels(channels,NULL,planes,count,stride,width,height,rowBytes,sizeof(Pixel_F),flags); }
vImage_Error vImageConvert_PlanarToChunkyF(const vImage_Buffer *planes[],void *channels[],
    unsigned count,size_t stride,vImagePixelCount width,vImagePixelCount height,size_t rowBytes,vImage_Flags flags)
{ return convertChannels(NULL,channels,planes,count,stride,width,height,rowBytes,sizeof(Pixel_F),flags); }

static const vImage_Flags convolutionEdges=kvImageCopyInPlace|kvImageBackgroundColorFill|
    kvImageEdgeExtend|kvImageTruncateKernel;

static vImage_Error checkConvolution(const vImage_Buffer *src,const vImage_Buffer *dest,
    size_t x,size_t y,uint32_t kh,uint32_t kw,size_t element,vImage_Flags flags)
{
    if (flags & ~(convolutionEdges|kvImageGetTempBufferSize|kvImageDoNotTile|kvImageLeaveAlphaUnchanged)) return kvImageUnknownFlagsBit;
    vImage_Flags edge=flags & convolutionEdges;
    if (!edge || (edge & (edge-1))) return kvImageInvalidEdgeStyle;
    if (!(kh & 1) || !(kw & 1)) return kvImageInvalidKernelSize;
    if (!src || !dest) return kvImageNullPointerArgument;
    if (!dest->width || !dest->height || src->width>(size_t)INT64_MAX-kw || src->height>(size_t)INT64_MAX-kh)
        return kvImageInvalidParameter;
    if (dest->width>src->width || dest->height>src->height) return kvImageRoiLargerThanInputBuffer;
    if (x>src->width-dest->width) return kvImageInvalidOffset_X;
    if (y>src->height-dest->height) return kvImageInvalidOffset_Y;
    if (flags & kvImageGetTempBufferSize) return kvImageNoError;
    size_t srcBytes,dstBytes;
    vImage_Error status=bufferExtent(src,element,&srcBytes);
    if (!status) status=bufferExtent(dest,element,&dstBytes);
    if (status) return status;
    return overlap(src,srcBytes,dest,dstBytes) ? kvImageOutOfPlaceOperationRequired : kvImageNoError;
}

typedef struct { int64_t begin,end; } PixelInterval;

static PixelInterval clippedPixels(int64_t center,int64_t radius,int64_t length)
{
    int64_t begin=center-radius,end=center+radius+1;
    return (PixelInterval){begin<0 ? 0 : begin,end>length ? length : end};
}

static bool isInterior(int64_t center,int64_t radius,int64_t length)
{
    return center>=radius && center+radius<length;
}

static int64_t edgeCoordinate(int64_t coordinate,int64_t length)
{
    if (coordinate<0) return 0;
    return coordinate<length ? coordinate : length-1;
}

static Pixel_8 rowPixel(const Pixel_8 *row,int64_t length,int64_t x,vImage_Flags edge,Pixel_8 background)
{
    if (x>=0 && x<length) return row[x];
    if (edge==kvImageEdgeExtend) return row[edgeCoordinate(x,length)];
    return edge==kvImageBackgroundColorFill ? background : 0;
}

static Pixel_8 normalizeConvolution(int64_t sum,int64_t divisor)
{
    if (!sum || (sum<0)!=(divisor<0)) return 0;
    uint64_t numerator=(uint64_t)(sum<0 ? -sum : sum);
    uint64_t denominator=(uint64_t)(divisor<0 ? -divisor : divisor);
    uint64_t value=numerator/denominator;
    if (value>=255) return 255;
    return (Pixel_8)(value+(numerator%denominator>=(denominator+1)/2));
}

vImage_Error vImageConvolve_Planar8(const vImage_Buffer *src,const vImage_Buffer *dest,void *temp,
    vImagePixelCount xOffset,vImagePixelCount yOffset,const int16_t *kernel,uint32_t kh,uint32_t kw,
    int32_t divisor,Pixel_8 background,vImage_Flags flags)
{
    (void)temp;
    if (flags&kvImageLeaveAlphaUnchanged) return kvImageUnknownFlagsBit;
    vImage_Error status=checkConvolution(src,dest,xOffset,yOffset,kh,kw,1,flags);
    if (status || (flags & kvImageGetTempBufferSize)) return status;
    if (!kernel) return kvImageNullPointerArgument;
    if (!divisor) return kvImageInvalidParameter;
    uint64_t area=(uint64_t)kh*kw;
    if (area>(INT64_MAX/2)/(32768*255) || area>SIZE_MAX/sizeof(*kernel)) return kvImageInvalidKernelSize;
    vImage_Flags edge=flags & convolutionEdges;
    int64_t totalWeight=0;
    if (edge==kvImageTruncateKernel || edge==kvImageBackgroundColorFill)
        for (size_t i=0;i<area;++i) totalWeight+=kernel[i];
    int64_t halfX=kw/2,halfY=kh/2,width=(int64_t)src->width,height=(int64_t)src->height;
    for (size_t y=0;y<dest->height;++y) {
        int64_t cy=(int64_t)(yOffset+y);
        Pixel_8 *output=(Pixel_8 *)dest->data+y*dest->rowBytes;
        const Pixel_8 *centerRow=(const Pixel_8 *)src->data+(size_t)cy*src->rowBytes;
        for (size_t x=0;x<dest->width;++x) {
            int64_t cx=(int64_t)(xOffset+x);
            bool inside=isInterior(cx,halfX,width) && isInterior(cy,halfY,height);
            if (!inside && edge==kvImageCopyInPlace) {
                output[x]=centerRow[cx];
                continue;
            }
            int64_t sum=0,usedWeight=0,adjustedDivisor=divisor;
            int64_t firstX=cx-halfX,firstY=cy-halfY;
            if (inside) {
                for (uint32_t ky=0;ky<kh;++ky) {
                    const Pixel_8 *row=(const Pixel_8 *)src->data+(firstY+ky)*src->rowBytes+firstX;
                    const int16_t *weights=kernel+(size_t)ky*kw;
                    for (uint32_t kx=0;kx<kw;++kx) sum+=(int32_t)row[kx]*weights[kx];
                }
            } else if (edge==kvImageEdgeExtend) {
                for (uint32_t ky=0;ky<kh;++ky) {
                    const Pixel_8 *row=(const Pixel_8 *)src->data+edgeCoordinate(firstY+ky,height)*src->rowBytes;
                    const int16_t *weights=kernel+(size_t)ky*kw;
                    for (uint32_t kx=0;kx<kw;++kx) sum+=(int32_t)row[edgeCoordinate(firstX+kx,width)]*weights[kx];
                }
            } else {
                PixelInterval columns=clippedPixels(cx,halfX,width),rows=clippedPixels(cy,halfY,height);
                for (int64_t sy=rows.begin;sy<rows.end;++sy) {
                    const Pixel_8 *row=(const Pixel_8 *)src->data+sy*src->rowBytes;
                    const int16_t *weights=kernel+(size_t)(sy-firstY)*kw;
                    for (int64_t sx=columns.begin;sx<columns.end;++sx) {
                        int16_t weight=weights[sx-firstX];
                        sum+=(int32_t)row[sx]*weight;
                        usedWeight+=weight;
                    }
                }
                if (edge==kvImageBackgroundColorFill) {
                    sum+=(totalWeight-usedWeight)*background;
                } else {
                    int64_t scaledDivisor;
                    if (!totalWeight || __builtin_mul_overflow((int64_t)divisor,usedWeight,&scaledDivisor) ||
                        (scaledDivisor==INT64_MIN && totalWeight==-1)) return kvImageInvalidParameter;
                    adjustedDivisor=scaledDivisor/totalWeight;
                    if (!adjustedDivisor || adjustedDivisor==INT64_MIN) return kvImageInvalidParameter;
                }
            }
            output[x]=normalizeConvolution(sum,adjustedDivisor);
        }
    }
    return kvImageNoError;
}

/* Add or remove a row of horizontal window sums from the vertical window. */
static void boxAccumulateRow(const vImage_Buffer *src,int64_t rowIndex,int64_t center,int64_t radius,
    size_t columns,uint64_t *sums,uint64_t repetitions,bool add,vImage_Flags edge,Pixel_8 background)
{
    int64_t width=(int64_t)src->width,height=(int64_t)src->height;
    if ((rowIndex<0 || rowIndex>=height) && edge!=kvImageEdgeExtend) {
        if (edge!=kvImageBackgroundColorFill) return;
        uint64_t weight=(uint64_t)background*(uint64_t)(radius*2+1)*repetitions;
        for (size_t x=0;x<columns;++x) sums[x]=add ? sums[x]+weight : sums[x]-weight;
        return;
    }
    const Pixel_8 *row=(const Pixel_8 *)src->data+edgeCoordinate(rowIndex,height)*src->rowBytes;
    PixelInterval pixels=clippedPixels(center,radius,width);
    uint64_t sum=0;
    for (int64_t x=pixels.begin;x<pixels.end;++x) sum+=row[x];
    int64_t left=center-radius,right=center+radius+1;
    if (left<0) sum+=(uint64_t)-left*rowPixel(row,width,left,edge,background);
    if (right>width) sum+=(uint64_t)(right-width)*rowPixel(row,width,right,edge,background);
    for (size_t x=0;x<columns;++x) {
        uint64_t weight=sum*repetitions;
        sums[x]=add ? sums[x]+weight : sums[x]-weight;
        if (x+1<columns) {
            sum-=rowPixel(row,width,left++,edge,background);
            sum+=rowPixel(row,width,right++,edge,background);
        }
    }
}

vImage_Error vImageBoxConvolve_Planar8(const vImage_Buffer *src,const vImage_Buffer *dest,void *temp,
    vImagePixelCount xOffset,vImagePixelCount yOffset,uint32_t kh,uint32_t kw,Pixel_8 background,vImage_Flags flags)
{
    if (flags&kvImageLeaveAlphaUnchanged) return kvImageUnknownFlagsBit;
    vImage_Error status=checkConvolution(src,dest,xOffset,yOffset,kh,kw,1,flags);
    if (status) return status;
    uint64_t area=(uint64_t)kh*kw;
    if (area>UINT64_MAX/256) return kvImageInvalidKernelSize;
    size_t alignment=_Alignof(uint64_t);
    if (dest->width>((size_t)LONG_MAX-alignment+1)/sizeof(uint64_t)) return kvImageInvalidParameter;
    size_t tempSize=dest->width*sizeof(uint64_t)+alignment-1;
    if (flags & kvImageGetTempBufferSize) return (vImage_Error)tempSize;
    void *storage=temp ? temp : malloc(tempSize);
    if (!storage) return kvImageMemoryAllocationError;
    uint64_t *sums=(uint64_t *)(((uintptr_t)storage+alignment-1)&~(uintptr_t)(alignment-1));
    memset(sums,0,dest->width*sizeof(*sums));
    vImage_Flags edge=flags & convolutionEdges;
    int64_t cx=(int64_t)xOffset,cy=(int64_t)yOffset,halfX=kw/2,halfY=kh/2;
    int64_t width=(int64_t)src->width,height=(int64_t)src->height;
    int64_t upper=cy-halfY,lower=cy+halfY+1;
    PixelInterval initialRows=clippedPixels(cy,halfY,height);
    for (int64_t row=initialRows.begin;row<initialRows.end;++row)
        boxAccumulateRow(src,row,cx,halfX,dest->width,sums,1,true,edge,background);
    if (upper<0) boxAccumulateRow(src,-1,cx,halfX,dest->width,sums,(uint64_t)-upper,true,edge,background);
    if (lower>height) boxAccumulateRow(src,height,cx,halfX,dest->width,sums,(uint64_t)(lower-height),true,edge,background);
    for (size_t y=0;y<dest->height;++y,++cy) {
        const Pixel_8 *centerRow=(const Pixel_8 *)src->data+(size_t)cy*src->rowBytes;
        Pixel_8 *output=(Pixel_8 *)dest->data+y*dest->rowBytes;
        bool insideY=isInterior(cy,halfY,height);
        PixelInterval rows=clippedPixels(cy,halfY,height);
        for (size_t x=0;x<dest->width;++x) {
            int64_t centerX=cx+(int64_t)x;
            if (edge==kvImageCopyInPlace && (!insideY || !isInterior(centerX,halfX,width))) {
                output[x]=centerRow[centerX];
            } else {
                uint64_t divisor=area;
                if (edge==kvImageTruncateKernel) {
                    PixelInterval pixels=clippedPixels(centerX,halfX,width);
                    divisor=(uint64_t)(pixels.end-pixels.begin)*(uint64_t)(rows.end-rows.begin);
                }
                output[x]=(Pixel_8)((sums[x]+divisor/2)/divisor);
            }
        }
        if (y+1<dest->height) {
            boxAccumulateRow(src,upper++,cx,halfX,dest->width,sums,1,false,edge,background);
            boxAccumulateRow(src,lower++,cx,halfX,dest->width,sums,1,true,edge,background);
        }
    }
    if (!temp) free(storage);
    return kvImageNoError;
}

static vImage_Error equalBuffers(const vImage_Buffer *src,const vImage_Buffer *dst,
                                 size_t inputElement,size_t outputElement,bool inPlace)
{
    if (!src || !dst) return kvImageNullPointerArgument;
    if (src->width!=dst->width || src->height!=dst->height) return kvImageBufferSizeMismatch;
    size_t sourceBytes,destinationBytes;
    vImage_Error status=bufferExtent(src,inputElement,&sourceBytes);
    if (!status) status=bufferExtent(dst,outputElement,&destinationBytes);
    if (status) return status;
    if (inPlace && src->data==dst->data && src->rowBytes==dst->rowBytes) return 0;
    return overlap(src,sourceBytes,dst,destinationBytes) ? kvImageOutOfPlaceOperationRequired : 0;
}

static vImage_Error colorBuffers(const vImage_Buffer *src,const vImage_Buffer *dst,size_t input,size_t output,
                                 vImage_Flags flags) {
    if (flags&~(kvImageDoNotTile|kvImageGetTempBufferSize)) return kvImageUnknownFlagsBit;
    if (!src || !dst) return kvImageNullPointerArgument;
    if (src->width<dst->width || src->height<dst->height) return kvImageRoiLargerThanInputBuffer;
    if (flags&kvImageGetTempBufferSize) return 0;
    size_t sourceBytes,destBytes;
    vImage_Error status=bufferExtent(src,input,&sourceBytes);
    if (!status) status=bufferExtent(dst,output,&destBytes);
    if (status) return status;
    if (overlap(src,sourceBytes,dst,destBytes) &&
        (src->data!=dst->data || src->rowBytes<dst->rowBytes || input<output)) return kvImageOutOfPlaceOperationRequired;
    return 0;
}
static uint8_t saturated(int64_t value) { return value<0?0:value>255?255:(uint8_t)value; }
static unsigned byteProduct(unsigned a,unsigned b) { return (a*b+127)/255; }

static vImage_Error rgbBytes(const vImage_Buffer *s,const vImage_Buffer *alpha,const vImage_Buffer *d,unsigned rIndex,
                             unsigned aIndex,bool expand,uint8_t fill,bool multiply,vImage_Flags flags) {
    unsigned in=expand?3:4,out=expand?4:3;
    vImage_Error status=colorBuffers(s,d,in,out,flags);
    if (!status && alpha) status=colorBuffers(alpha,d,1,out,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    unsigned gIndex=aIndex==0?2:1, bIndex=rIndex==0?2:rIndex==2?0:3;
    for (size_t y=0;y<d->height;++y) {
        const uint8_t *p=(const uint8_t *)s->data+y*s->rowBytes;
        const uint8_t *a=alpha?(const uint8_t *)alpha->data+y*alpha->rowBytes:NULL;
        uint8_t *q=(uint8_t *)d->data+y*d->rowBytes;
        for (size_t x=0;x<d->width;++x,p+=in,q+=out) {
            uint8_t rgb[3];
            if (expand) {
                memcpy(rgb,p,3); unsigned opacity=a?a[x]:fill;
                if (multiply) for (unsigned i=0;i<3;++i) rgb[i]=byteProduct(rgb[i],opacity);
                q[rIndex]=rgb[0]; q[gIndex]=rgb[1]; q[bIndex]=rgb[2]; q[aIndex]=opacity;
            } else {
                rgb[0]=p[rIndex]; rgb[1]=p[gIndex]; rgb[2]=p[bIndex];
                memcpy(q,rgb,3);
            }
        }
    }
    return 0;
}
vImage_Error vImageConvert_ARGB8888toRGB888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return rgbBytes(s,NULL,d,1,0,false,0,false,f); }
vImage_Error vImageConvert_RGBA8888toRGB888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return rgbBytes(s,NULL,d,0,3,false,0,false,f); }
vImage_Error vImageConvert_BGRA8888toRGB888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return rgbBytes(s,NULL,d,2,3,false,0,false,f); }
vImage_Error vImageConvert_RGB888toARGB8888(const vImage_Buffer *s,const vImage_Buffer *a,uint8_t fill,const vImage_Buffer *d,bool premultiply,vImage_Flags f)
{ return rgbBytes(s,a,d,1,0,true,fill,premultiply,f); }
vImage_Error vImageConvert_RGB888toRGBA8888(const vImage_Buffer *s,const vImage_Buffer *a,uint8_t fill,const vImage_Buffer *d,bool premultiply,vImage_Flags f)
{ return rgbBytes(s,a,d,0,3,true,fill,premultiply,f); }
vImage_Error vImageConvert_RGB888toBGRA8888(const vImage_Buffer *s,const vImage_Buffer *a,uint8_t fill,const vImage_Buffer *d,bool premultiply,vImage_Flags f)
{ return rgbBytes(s,a,d,2,3,true,fill,premultiply,f); }

vImage_Error vImageConvert_ARGB16UToARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,const uint8_t map[4],
                                             uint8_t mask,const uint8_t bg[4],vImage_Flags flags) {
    if (!map || !bg) return kvImageNullPointerArgument;
    for (unsigned c=0;c<4;++c) if (map[c]>3) return kvImageInvalidParameter;
    vImage_Error status=colorBuffers(s,d,8,4,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    for (size_t y=0;y<d->height;++y) {
        const uint8_t *p=(const uint8_t *)s->data+y*s->rowBytes;
        uint8_t *q=(uint8_t *)d->data+y*d->rowBytes;
        for (size_t x=0;x<d->width;++x,p+=8,q+=4) {
            uint16_t pixel[4]; memcpy(pixel,p,8);
            for (unsigned c=0;c<4;++c) q[c]=(mask&(8u>>c))?bg[c]:(pixel[map[c]]*255u+32767u)/65535u;
        }
    }
    return 0;
}
vImage_Error vImageConvert_Planar16FtoPlanar8(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags flags) {
    vImage_Error status=colorBuffers(s,d,2,1,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    for (size_t y=0;y<d->height;++y) {
        const uint8_t *p=(const uint8_t *)s->data+y*s->rowBytes;
        uint8_t *q=(uint8_t *)d->data+y*d->rowBytes;
        for (size_t x=0;x<d->width;++x) {
            uint16_t bits; memcpy(&bits,p+x*2,2); float value=mine_half_to_float(bits);
            q[x]=!(value>0)?0:value>=1?255:(uint8_t)lrintf(value*255);
        }
    }
    return 0;
}
vImage_Error vImagePremultiplyData_RGBA8888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags flags) {
    vImage_Error status=colorBuffers(s,d,4,4,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    for (size_t y=0;y<d->height;++y) {
        const uint8_t *p=(const uint8_t *)s->data+y*s->rowBytes;
        uint8_t *q=(uint8_t *)d->data+y*d->rowBytes;
        for (size_t x=0;x<d->width;++x,p+=4,q+=4) {
            uint8_t alpha=p[3]; for(unsigned c=0;c<3;++c) q[c]=byteProduct(p[c],alpha); q[3]=alpha;
        }
    }
    return 0;
}
enum Blend { sourceOver, darken, lighten, multiply, screen };
static vImage_Error blendPixels(const vImage_Buffer *top,const vImage_Buffer *bottom,const vImage_Buffer *d,enum Blend op,vImage_Flags flags) {
    vImage_Error status=colorBuffers(top,d,4,4,flags);
    if (!status) status=colorBuffers(bottom,d,4,4,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    for (size_t y=0;y<d->height;++y) {
        const uint8_t *a=(const uint8_t *)top->data+y*top->rowBytes,*b=(const uint8_t *)bottom->data+y*bottom->rowBytes;
        uint8_t *q=(uint8_t *)d->data+y*d->rowBytes;
        for (size_t x=0;x<d->width;++x,a+=4,b+=4,q+=4) {
            unsigned at=a[3],ab=b[3];
            for(unsigned c=0;c<3;++c) {
                unsigned t=a[c],v=b[c],front=t+byteProduct(255-at,v),back=v+byteProduct(255-ab,t);
                switch(op) {
                case darken:q[c]=saturated(front<back?front:back);break;
                case lighten:q[c]=saturated(front>back?front:back);break;
                case multiply:q[c]=saturated(((255-at)*v+(255-ab)*t+t*v+127)/255);break;
                case screen:q[c]=saturated(t+v-byteProduct(t,v));break;
                default:q[c]=saturated(front);break;
                }
            }
            q[3]=at+byteProduct(255-at,ab);
        }
    }
    return 0;
}
vImage_Error vImagePremultipliedAlphaBlend_BGRA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f)
{ return blendPixels(a,b,d,sourceOver,f); }
vImage_Error vImagePremultipliedAlphaBlendMultiply_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f)
{ return blendPixels(a,b,d,multiply,f); }
vImage_Error vImagePremultipliedAlphaBlendScreen_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f)
{ return blendPixels(a,b,d,screen,f); }
vImage_Error vImagePremultipliedAlphaBlendLighten_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f)
{ return blendPixels(a,b,d,lighten,f); }
vImage_Error vImagePremultipliedAlphaBlendDarken_RGBA8888(const vImage_Buffer *a,const vImage_Buffer *b,const vImage_Buffer *d,vImage_Flags f)
{ return blendPixels(a,b,d,darken,f); }

static vImage_Error matrixBytes(const vImage_Buffer *s,const vImage_Buffer *d,const int16_t *matrix,int32_t divisor,
                                const int16_t *pre,const int32_t *post,unsigned count,vImage_Flags flags) {
    if (!matrix) return kvImageNullPointerArgument;
    if (!divisor) return kvImageInvalidParameter;
    vImage_Error status=colorBuffers(s,d,4,count,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    for (size_t y=0;y<d->height;++y) {
        const uint8_t *p=(const uint8_t *)s->data+y*s->rowBytes;
        uint8_t *q=(uint8_t *)d->data+y*d->rowBytes;
        for (size_t x=0;x<d->width;++x,p+=4,q+=count) {
            int32_t v[4]; for(unsigned c=0;c<4;++c) v[c]=p[c]+(pre?pre[c]:0);
            for (unsigned out=0;out<count;++out) {
                int64_t total=post?post[out]:divisor/2;
                for (unsigned c=0;c<4;++c) total+=(int64_t)v[c]*matrix[c*count+out];
                q[out]=saturated(total/divisor);
            }
        }
    }
    return 0;
}
vImage_Error vImageMatrixMultiply_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,const int16_t matrix[16],int32_t divisor,
                                          const int16_t *pre,const int32_t *post,vImage_Flags f)
{ return matrixBytes(s,d,matrix,divisor,pre,post,4,f); }
vImage_Error vImageMatrixMultiply_ARGB8888ToPlanar8(const vImage_Buffer *s,const vImage_Buffer *d,const int16_t matrix[4],int32_t divisor,
                                                   const int16_t *pre,int32_t post,vImage_Flags f)
{ return matrixBytes(s,d,matrix,divisor,pre,&post,1,f); }

vImage_Error vImageBufferFill_ARGBFFFF(const vImage_Buffer *dst,const Pixel_F color[4],vImage_Flags flags)
{
    if (!color) return kvImageNullPointerArgument;
    if (flags & ~(kvImageDoNotTile|kvImageLeaveAlphaUnchanged)) return kvImageUnknownFlagsBit;
    size_t extent;
    vImage_Error status=bufferExtent(dst,4*sizeof(Pixel_F),&extent);
    if (status) return status;
    Pixel_F value[4];
    memcpy(value,color,sizeof(value));
    size_t offset=(flags&kvImageLeaveAlphaUnchanged)?sizeof(Pixel_F):0;
    for (size_t y=0;y<dst->height;++y) {
        unsigned char *row=(unsigned char *)dst->data+y*dst->rowBytes;
        for (size_t x=0;x<dst->width;++x)
            memcpy(row+x*sizeof(value)+offset,(const unsigned char *)value+offset,sizeof(value)-offset);
    }
    return 0;
}

static vImage_Error halfConvert(const vImage_Buffer *src,const vImage_Buffer *dst,vImage_Flags flags,bool expand)
{
    if (flags & ~kvImageDoNotTile) return kvImageUnknownFlagsBit;
    size_t inputElement=expand?sizeof(Pixel_16F):sizeof(Pixel_F);
    size_t outputElement=expand?sizeof(Pixel_F):sizeof(Pixel_16F);
    vImage_Error status=equalBuffers(src,dst,inputElement,outputElement,false);
    if (status) return status;
    for (size_t y=0;y<src->height;++y) {
        const unsigned char *input=(const unsigned char *)src->data+y*src->rowBytes;
        unsigned char *output=(unsigned char *)dst->data+y*dst->rowBytes;
        if (expand) {
            for (size_t x=0;x<src->width;++x) {
                Pixel_16F bits;
                memcpy(&bits,input+x*sizeof(bits),sizeof(bits));
                Pixel_F value=mine_half_to_float(bits);
                memcpy(output+x*sizeof(value),&value,sizeof(value));
            }
        } else {
            for (size_t x=0;x<src->width;++x) {
                Pixel_F value;
                memcpy(&value,input+x*sizeof(value),sizeof(value));
                Pixel_16F bits=mine_float_to_half(value);
                memcpy(output+x*sizeof(bits),&bits,sizeof(bits));
            }
        }
    }
    return 0;
}

vImage_Error vImageConvert_Planar16FtoPlanarF(const vImage_Buffer *src,const vImage_Buffer *dst,vImage_Flags flags)
{ return halfConvert(src,dst,flags,true); }
vImage_Error vImageConvert_PlanarFtoPlanar16F(const vImage_Buffer *src,const vImage_Buffer *dst,vImage_Flags flags)
{ return halfConvert(src,dst,flags,false); }

static vImage_Error reflect(const vImage_Buffer *src,const vImage_Buffer *dst,vImage_Flags flags,size_t pixel,bool horizontal)
{
    if (flags & ~kvImageDoNotTile) return kvImageUnknownFlagsBit;
    vImage_Error status=equalBuffers(src,dst,pixel,pixel,false);
    if (status) return status;
    for (size_t y=0;y<dst->height;++y) {
        unsigned char *out=(unsigned char *)dst->data+y*dst->rowBytes;
        const unsigned char *in=(const unsigned char *)src->data+(horizontal?y:src->height-y-1)*src->rowBytes;
        if (!horizontal) memcpy(out,in,src->width*pixel);
        else for (size_t x=0;x<dst->width;++x) memcpy(out+x*pixel,in+(src->width-x-1)*pixel,pixel);
    }
    return 0;
}
vImage_Error vImageHorizontalReflect_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return reflect(s,d,f,4,true); }
vImage_Error vImageHorizontalReflect_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return reflect(s,d,f,1,true); }
vImage_Error vImageHorizontalReflect_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return reflect(s,d,f,2,true); }
vImage_Error vImageVerticalReflect_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return reflect(s,d,f,4,false); }
vImage_Error vImageVerticalReflect_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return reflect(s,d,f,1,false); }
vImage_Error vImageVerticalReflect_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,vImage_Flags f)
{ return reflect(s,d,f,2,false); }

static vImage_Error rotateRightAngle(const vImage_Buffer *src,const vImage_Buffer *dst,
    uint8_t rotation,const void *background,size_t element,vImage_Flags flags)
{
    if (flags & ~(kvImageDoNotTile|kvImageBackgroundColorFill)) return kvImageUnknownFlagsBit;
    if (rotation>3) return kvImageInvalidParameter;
    if ((flags&kvImageBackgroundColorFill) && !background) return kvImageNullPointerArgument;
    size_t inputBytes,outputBytes;
    vImage_Error status=bufferExtent(src,element,&inputBytes);
    if (!status) status=bufferExtent(dst,element,&outputBytes);
    if (status) return status;
    if (overlap(src,inputBytes,dst,outputBytes)) return kvImageOutOfPlaceOperationRequired;
    if (src->width>INT_MAX || src->height>INT_MAX || dst->width>INT_MAX || dst->height>INT_MAX)
        return kvImageInvalidParameter;
    int64_t width=(int64_t)src->width,height=(int64_t)src->height;
    int64_t originX=((int64_t)dst->width-((rotation&1)?height:width))/2;
    int64_t originY=((int64_t)dst->height-((rotation&1)?width:height))/2;
    for (size_t y=0;y<dst->height;++y) {
        unsigned char *output=(unsigned char *)dst->data+y*dst->rowBytes;
        for (size_t x=0;x<dst->width;++x) {
            int64_t relativeX=(int64_t)x-originX,relativeY=(int64_t)y-originY,sx,sy;
            switch (rotation) {
            case kRotate90DegreesClockwise: sx=relativeY;sy=height-1-relativeX;break;
            case kRotate180DegreesClockwise: sx=width-1-relativeX;sy=height-1-relativeY;break;
            case kRotate270DegreesClockwise: sx=width-1-relativeY;sy=relativeX;break;
            default: sx=relativeX;sy=relativeY;break;
            }
            if (sx>=0 && sy>=0 && sx<width && sy<height)
                memcpy(output+x*element,(const unsigned char *)src->data+sy*src->rowBytes+sx*element,element);
            else if (flags&kvImageBackgroundColorFill) memcpy(output+x*element,background,element);
        }
    }
    return 0;
}

vImage_Error vImageRotate90_ARGB8888(const vImage_Buffer *src,const vImage_Buffer *dst,uint8_t rotation,
    const Pixel_8 background[4],vImage_Flags flags)
{ return rotateRightAngle(src,dst,rotation,background,4,flags); }
vImage_Error vImageRotate90_Planar8(const vImage_Buffer *src,const vImage_Buffer *dst,uint8_t rotation,
    Pixel_8 background,vImage_Flags flags)
{ return rotateRightAngle(src,dst,rotation,&background,sizeof(background),flags); }
vImage_Error vImageRotate90_PlanarF(const vImage_Buffer *src,const vImage_Buffer *dst,uint8_t rotation,
    Pixel_F background,vImage_Flags flags)
{ return rotateRightAngle(src,dst,rotation,&background,sizeof(background),flags); }

static vImage_Error affine8(const vImage_Buffer *src,const vImage_Buffer *dst,void *temp,
    const CGAffineTransform *transform,const Pixel_8 *background,vImage_Flags flags,unsigned channels)
{
    (void)temp;
    const vImage_Flags allowed=kvImageDoNotTile|kvImageHighQualityResampling|kvImageGetTempBufferSize|
        kvImageBackgroundColorFill|kvImageEdgeExtend;
    if (flags&~allowed) return kvImageUnknownFlagsBit;
    if ((flags&kvImageBackgroundColorFill) && (flags&kvImageEdgeExtend)) return kvImageInvalidEdgeStyle;
    if (!src || !dst || !transform || ((flags&kvImageBackgroundColorFill)&&!background)) return kvImageNullPointerArgument;
    double a=transform->a,b=transform->b,c=transform->c,d=transform->d,tx=transform->tx,ty=transform->ty;
    double determinant=a*d-b*c;
    if (!determinant || !isfinite(determinant) || !isfinite(tx) || !isfinite(ty)) return kvImageInvalidParameter;
    if (flags&kvImageGetTempBufferSize) return 0;
    size_t inputBytes,outputBytes;
    vImage_Error status=bufferExtent(src,channels,&inputBytes);
    if (!status) status=bufferExtent(dst,channels,&outputBytes);
    if (status) return status;
    if (overlap(src,inputBytes,dst,outputBytes)) return kvImageOutOfPlaceOperationRequired;
    if (src->width>INT_MAX || src->height>INT_MAX || dst->width>INT_MAX || dst->height>INT_MAX)
        return kvImageInvalidParameter;
    int64_t width=(int64_t)src->width,height=(int64_t)src->height;
    unsigned radius=flags&kvImageHighQualityResampling?5:3;
    const Pixel_8 zero[4]={0};
    if (!background) background=zero;
    bool extend=(flags&kvImageEdgeExtend)!=0;
    double inverse=1.0/determinant;
    for (size_t y=0;y<dst->height;++y) {
        unsigned char *row=(unsigned char *)dst->data+y*dst->rowBytes;
        double dy=(double)y+.5-ty;
        for (size_t x=0;x<dst->width;++x) {
            double dx=(double)x+.5-tx;
            double sx=(d*dx-c*dy)*inverse-.5,sy=(a*dy-b*dx)*inverse-.5;
            if (extend) { sx=fmax(-(double)radius,fmin(width+radius,sx));sy=fmax(-(double)radius,fmin(height+radius,sy)); }
            else if (sx<-(double)radius || sy<-(double)radius || sx>=width+radius || sy>=height+radius) {
                memcpy(row+x*channels,background,channels);continue;
            }
            int64_t ix=(int64_t)floor(sx),iy=(int64_t)floor(sy);
            if (sx==ix && sy==iy) {
                bool inside=ix>=0&&ix<width&&iy>=0&&iy<height;
                if (extend) { ix=edgeCoordinate(ix,width);iy=edgeCoordinate(iy,height);inside=true; }
                const Pixel_8 *pixel=inside?(const Pixel_8 *)src->data+iy*src->rowBytes+ix*channels:background;
                memcpy(row+x*channels,pixel,channels);continue;
            }
            int64_t left=ix+1-radius,top=iy+1-radius;
            float horizontal[10],vertical[10],sum[4]={0};
            double total=0;
            for (unsigned k=0;k<2*radius;++k) {
                horizontal[k]=lanczosWindow(left+k-sx,radius);
                vertical[k]=lanczosWindow(top+k-sy,radius);
            }
            for (unsigned ky=0;ky<2*radius;++ky) {
                int64_t sy0=top+ky;
                if (extend) sy0=edgeCoordinate(sy0,height);
                for (unsigned kx=0;kx<2*radius;++kx) {
                    int64_t sx0=left+kx;
                    if (extend) sx0=edgeCoordinate(sx0,width);
                    bool inside=sx0>=0&&sx0<width&&sy0>=0&&sy0<height;
                    const Pixel_8 *pixel=inside?(const Pixel_8 *)src->data+sy0*src->rowBytes+sx0*channels:background;
                    float weight=horizontal[kx]*vertical[ky];
                    for (unsigned k=0;k<channels;++k) sum[k]+=pixel[k]*weight;
                    total+=weight;
                }
            }
            for (unsigned k=0;k<channels;++k) putPixel(row,x*channels+k,false,total?(float)(sum[k]/total):background[k]);
        }
    }
    return 0;
}

vImage_Error vImageAffineWarp_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,
    const vImage_AffineTransform *t,const Pixel_8 bg[4],vImage_Flags flags)
{
    if (!t) return kvImageNullPointerArgument;
    CGAffineTransform v={t->a,t->b,t->c,t->d,t->tx,t->ty};
    return affine8(s,d,temp,&v,bg,flags,4);
}
vImage_Error vImageAffineWarpCG_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,
    const CGAffineTransform *t,const Pixel_8 bg[4],vImage_Flags flags)
{ return affine8(s,d,temp,t,bg,flags,4); }
vImage_Error vImageAffineWarpCG_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,
    const CGAffineTransform *t,Pixel_8 bg,vImage_Flags flags)
{ return affine8(s,d,temp,t,&bg,flags,1); }
static vImage_Error rotate8(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,float angle,
                            const Pixel_8 *background,vImage_Flags flags,unsigned channels)
{
    if (!s || !d) return kvImageNullPointerArgument;
    double c=cos(angle),q=sin(angle);
    CGAffineTransform transform={c,-q,q,c,
        ((double)d->width-c*s->width-q*s->height)/2,((double)d->height+q*s->width-c*s->height)/2};
    return affine8(s,d,temp,&transform,background,flags,channels);
}
vImage_Error vImageRotate_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,float angle,const Pixel_8 bg[4],vImage_Flags flags)
{ return rotate8(s,d,temp,angle,bg,flags,4); }
vImage_Error vImageRotate_Planar8(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,float angle,Pixel_8 bg,vImage_Flags flags)
{ return rotate8(s,d,temp,angle,&bg,flags,1); }
vImage_Error vImageRotate90_Planar16U(const vImage_Buffer *s,const vImage_Buffer *d,uint8_t rotation,uint16_t bg,vImage_Flags flags)
{ return rotateRightAngle(s,d,rotation,&bg,2,flags); }

static vImage_Error convolveChannels(const vImage_Buffer *src,const vImage_Buffer *dst,
    size_t xOffset,size_t yOffset,const void *kernel,uint32_t kh,uint32_t kw,int32_t divisor,
    const void *background,vImage_Flags flags,unsigned channels,bool floating)
{
    size_t element=channels*(floating?sizeof(Pixel_F):sizeof(Pixel_8));
    vImage_Error status=checkConvolution(src,dst,xOffset,yOffset,kh,kw,element,flags);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    if (!kernel || ((flags&kvImageBackgroundColorFill)&&!background)) return kvImageNullPointerArgument;
    size_t kernelElement=floating?sizeof(Pixel_F):sizeof(int16_t);
    if ((uint64_t)kh*kw>SIZE_MAX/kernelElement) return kvImageInvalidKernelSize;
    if (!floating && !divisor) return kvImageInvalidParameter;
    unsigned first=(channels==4 && (flags&kvImageLeaveAlphaUnchanged))?1:0;
    vImage_Flags edge=flags&convolutionEdges;
    int64_t width=(int64_t)src->width,height=(int64_t)src->height,halfX=kw/2,halfY=kh/2;
    double fullWeight=0;
    if (edge==kvImageTruncateKernel) {
        for (size_t n=0;n<(size_t)kh*kw;++n)
            fullWeight+=floating?((const Pixel_F *)kernel)[n]:((const int16_t *)kernel)[n];
    }
    for (size_t y=0;y<dst->height;++y) {
        int64_t cy=(int64_t)(yOffset+y);
        unsigned char *output=(unsigned char *)dst->data+y*dst->rowBytes;
        const unsigned char *center=(const unsigned char *)src->data+cy*src->rowBytes;
        bool verticalInterior=isInterior(cy,halfY,height);
        for (size_t x=0;x<dst->width;++x) {
            int64_t cx=(int64_t)(xOffset+x);
            const unsigned char *original=center+cx*element;
            bool inside=verticalInterior&&isInterior(cx,halfX,width);
            if (!inside&&edge==kvImageCopyInPlace) {memcpy(output+x*element,original,element);continue;}
            if (first)memcpy(output+x*element,original,element/channels);
            double sum[4]={0},usedWeight=0;
            for (uint32_t ky=0;ky<kh;++ky) {
                int64_t sy=cy-halfY+ky;
                if (!inside&&edge==kvImageEdgeExtend) sy=edgeCoordinate(sy,height);
                const unsigned char *source=sy>=0&&sy<height?(const unsigned char *)src->data+sy*src->rowBytes:NULL;
                for (uint32_t kx=0;kx<kw;++kx) {
                    int64_t sx=cx-halfX+kx;
                    if (!inside&&edge==kvImageEdgeExtend) sx=edgeCoordinate(sx,width);
                    const unsigned char *pixel=source&&sx>=0&&sx<width?source+sx*element:NULL;
                    if (!pixel&&edge==kvImageBackgroundColorFill) pixel=background;
                    if (!pixel) continue;
                    size_t index=(size_t)ky*kw+kx;
                    double weight=floating?((const Pixel_F *)kernel)[index]:((const int16_t *)kernel)[index];
                    for (unsigned c=first;c<channels;++c) sum[c]+=weight*pixelAt(pixel,c,floating);
                    usedWeight+=weight;
                }
            }
            double scale=floating?1.0:1.0/divisor;
            if (!inside&&edge==kvImageTruncateKernel&&usedWeight!=0&&fullWeight!=0) scale*=fullWeight/usedWeight;
            for (unsigned c=first;c<channels;++c) putPixel(output,x*channels+c,floating,(float)(sum[c]*scale));
        }
    }
    return 0;
}

vImage_Error vImageConvolve_ARGB8888(const vImage_Buffer *src,const vImage_Buffer *dst,void *temp,
    vImagePixelCount x,vImagePixelCount y,const int16_t *kernel,uint32_t kh,uint32_t kw,
    int32_t divisor,const Pixel_8 background[4],vImage_Flags flags)
{ (void)temp; return convolveChannels(src,dst,x,y,kernel,kh,kw,divisor,background,flags,4,false); }
vImage_Error vImageConvolve_ARGBFFFF(const vImage_Buffer *src,const vImage_Buffer *dst,void *temp,
    vImagePixelCount x,vImagePixelCount y,const Pixel_F *kernel,uint32_t kh,uint32_t kw,
    const Pixel_F background[4],vImage_Flags flags)
{ (void)temp; return convolveChannels(src,dst,x,y,kernel,kh,kw,1,background,flags,4,true); }
vImage_Error vImageConvolve_PlanarF(const vImage_Buffer *src,const vImage_Buffer *dst,void *temp,
    vImagePixelCount x,vImagePixelCount y,const Pixel_F *kernel,uint32_t kh,uint32_t kw,
    Pixel_F background,vImage_Flags flags)
{
    (void)temp;
    if (flags&kvImageLeaveAlphaUnchanged) return kvImageUnknownFlagsBit;
    return convolveChannels(src,dst,x,y,kernel,kh,kw,1,&background,flags,1,true);
}

static vImage_Error morphology(const vImage_Buffer *src,const vImage_Buffer *dst,
    size_t xOffset,size_t yOffset,const void *kernel,size_t kh,size_t kw,vImage_Flags flags,bool dilate,bool floating,unsigned channels,bool flat)
{
    if (flags&~(kvImageDoNotTile|kvImageEdgeExtend|(channels==4?kvImageLeaveAlphaUnchanged:0)|(flat?kvImageGetTempBufferSize:0))) return kvImageUnknownFlagsBit;
    if (!kernel && !flat) return kvImageNullPointerArgument;
    size_t element=(floating?sizeof(Pixel_F):sizeof(Pixel_8))*channels;
    if (!kh || !kw || kh>UINT32_MAX || kw>UINT32_MAX || kh>SIZE_MAX/kw/element) return kvImageInvalidKernelSize;
    vImage_Error status=checkConvolution(src,dst,xOffset,yOffset,(uint32_t)kh,(uint32_t)kw,element,flags|kvImageEdgeExtend);
    if (status || (flags&kvImageGetTempBufferSize)) return status;
    int64_t width=(int64_t)src->width,height=(int64_t)src->height;
    int64_t halfX=kw/2,halfY=kh/2;
    for (size_t y=0;y<dst->height;++y) {
        unsigned char *output=(unsigned char *)dst->data+y*dst->rowBytes;
        int64_t cy=(int64_t)(yOffset+y);
        for (size_t x=0;x<dst->width;++x) {
            int64_t cx=(int64_t)(xOffset+x);
            float initial=dilate?-INFINITY:INFINITY;
            float result[4]={initial,initial,initial,initial};
            for (size_t ky=0;ky<kh;++ky) {
                int64_t sy=edgeCoordinate(cy-halfY+(int64_t)ky,height);
                const unsigned char *row=(const unsigned char *)src->data+sy*src->rowBytes;
                for (size_t kx=0;kx<kw;++kx) {
                    int64_t sx=edgeCoordinate(cx-halfX+(int64_t)kx,width);
                    size_t index=dilate?(kh-1-ky)*kw+(kw-1-kx):ky*kw+kx;
                    float height=flat?0:pixelAt(kernel,index,floating);
                    for (unsigned c=0;c<channels;++c) {
                        float pixel=pixelAt(row,sx*channels+c,floating);
                        result[c]=dilate?fmaxf(result[c],pixel+height):fminf(result[c],pixel-height);
                    }
                }
            }
            if (flags&kvImageLeaveAlphaUnchanged) result[0]=*((uint8_t *)src->data+cy*src->rowBytes+cx*4);
            for (unsigned c=0;c<channels;++c) putPixel(output,x*channels+c,floating,result[c]);
        }
    }
    return 0;
}

vImage_Error vImageDilate_Planar8(const vImage_Buffer *src,const vImage_Buffer *dst,vImagePixelCount x,
    vImagePixelCount y,const Pixel_8 *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags flags)
{ return morphology(src,dst,x,y,kernel,kh,kw,flags,true,false,1,false); }
vImage_Error vImageErode_Planar8(const vImage_Buffer *src,const vImage_Buffer *dst,vImagePixelCount x,
    vImagePixelCount y,const Pixel_8 *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags flags)
{ return morphology(src,dst,x,y,kernel,kh,kw,flags,false,false,1,false); }
vImage_Error vImageDilate_PlanarF(const vImage_Buffer *src,const vImage_Buffer *dst,vImagePixelCount x,
    vImagePixelCount y,const Pixel_F *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags flags)
{ return morphology(src,dst,x,y,kernel,kh,kw,flags,true,true,1,false); }

vImage_Error vImageDilate_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImagePixelCount x,vImagePixelCount y,
    const uint8_t *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f)
{ return morphology(s,d,x,y,kernel,kh,kw,f,true,false,4,false); }
vImage_Error vImageErode_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,vImagePixelCount x,vImagePixelCount y,
    const uint8_t *kernel,vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f)
{ return morphology(s,d,x,y,kernel,kh,kw,f,false,false,4,false); }
vImage_Error vImageMax_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImagePixelCount x,vImagePixelCount y,
    vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f)
{ (void)temp; return morphology(s,d,x,y,NULL,kh,kw,f,true,false,4,true); }
vImage_Error vImageMin_ARGB8888(const vImage_Buffer *s,const vImage_Buffer *d,void *temp,vImagePixelCount x,vImagePixelCount y,
    vImagePixelCount kh,vImagePixelCount kw,vImage_Flags f)
{ (void)temp; return morphology(s,d,x,y,NULL,kh,kw,f,false,false,4,true); }

vImage_Error vImageHistogramCalculation_ARGB8888(const vImage_Buffer *src,vImagePixelCount *histograms[4],vImage_Flags flags)
{
    if (!histograms) return kvImageNullPointerArgument;
    if (flags&~(kvImageDoNotTile|kvImageLeaveAlphaUnchanged)) return kvImageUnknownFlagsBit;
    size_t extent;
    vImage_Error status=bufferExtent(src,4,&extent);
    if (status) return status;
    unsigned first=(flags&kvImageLeaveAlphaUnchanged)?1:0;
    for (unsigned c=first;c<4;++c)if (!histograms[c])return kvImageNullPointerArgument;
    for (unsigned c=first;c<4;++c)memset(histograms[c],0,256*sizeof(vImagePixelCount));
    for (size_t y=0;y<src->height;++y) {
        const Pixel_8 *row=(const Pixel_8 *)src->data+y*src->rowBytes;
        for (size_t x=0;x<src->width;++x)
            for (unsigned c=first;c<4;++c)histograms[c][row[x*4+c]]++;
    }
    return 0;
}

vImage_Error vImageContrastStretch_ARGB8888(const vImage_Buffer *src,const vImage_Buffer *dst,vImage_Flags flags)
{
    if (flags&~(kvImageDoNotTile|kvImageLeaveAlphaUnchanged)) return kvImageUnknownFlagsBit;
    vImage_Error status=equalBuffers(src,dst,4,4,true);
    if (status) return status;
    vImagePixelCount values[4][256];
    vImagePixelCount *channels[]={values[0],values[1],values[2],values[3]};
    status=vImageHistogramCalculation_ARGB8888(src,channels,flags);
    if (status) return status;
    unsigned first=(flags&kvImageLeaveAlphaUnchanged)?1:0;
    Pixel_8 lut[4][256];
    for (unsigned c=0;c<4;++c) {
        unsigned low=0,high=255;
        if(c>=first) {
            while (low<high&&!values[c][low]) ++low;
            while (high>low&&!values[c][high]) --high;
        }
        for (unsigned n=0;n<256;++n) {
            if (low==high)lut[c][n]=(Pixel_8)n;
            else if (n<=low)lut[c][n]=0;
            else if (n>=high)lut[c][n]=255;
            else lut[c][n]=(Pixel_8)(((n-low)*255+(high-low)/2)/(high-low));
        }
    }
    for (size_t y=0;y<dst->height;++y) {
        const Pixel_8 *input=(const Pixel_8 *)src->data+y*src->rowBytes;
        Pixel_8 *output=(Pixel_8 *)dst->data+y*dst->rowBytes;
        for (size_t x=0;x<dst->width;++x)
            for (unsigned c=0;c<4;++c)output[x*4+c]=lut[c][input[x*4+c]];
    }
    return 0;
}
