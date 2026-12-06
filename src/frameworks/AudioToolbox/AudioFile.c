/* SPDX-License-Identifier: MIT -- streaming PCM, WAV/AIFF and CAF packet files. */
#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct { uint32_t id; uint64_t header,offset,length; } Chunk;
typedef struct { uint64_t offset; uint32_t size,frames; } Packet;
struct OpaqueAudioFileID {
    pthread_mutex_t lock;
    int fd;
    AudioFileTypeID type;
    AudioFilePermissions permissions;
    AudioStreamBasicDescription format;
    int little, defer, dirty, unboundedData, packetTableSet;
    uint32_t edits;
    Chunk *chunks;
    size_t chunkCount,chunkCapacity;
    size_t dataIndex,commIndex;
    Packet *packets;
    uint64_t packetCount,packetCapacity,frames;
    uint32_t maxPacket;
    uint64_t size;
    AudioFilePacketTableInfo packetTable;
};

static uint32_t load32(const uint8_t *bytes,int little) {
    uint32_t value;
    memcpy(&value,bytes,4);
    return little?value:__builtin_bswap32(value);
}
static uint16_t load16(const uint8_t *bytes,int little) {
    uint16_t value;
    memcpy(&value,bytes,2);
    return little?value:__builtin_bswap16(value);
}
static uint64_t load64(const uint8_t *bytes) {
    uint64_t value;
    memcpy(&value,bytes,8);
    return __builtin_bswap64(value);
}
static void store32(uint8_t *bytes,uint32_t value,int little) {
    if (!little)value=__builtin_bswap32(value);
    memcpy(bytes,&value,4);
}
static void store16(uint8_t *bytes,uint16_t value,int little) {
    if (!little)value=__builtin_bswap16(value);
    memcpy(bytes,&value,2);
}
static void store64(uint8_t *bytes,uint64_t value) {
    value=__builtin_bswap64(value);
    memcpy(bytes,&value,8);
}

static OSStatus ioError(void) {
    if (errno==EACCES || errno==EPERM || errno==EROFS)return kAudioFilePermissionsError;
    if (errno==ENOENT || errno==ENOTDIR)return kAudioFileFileNotFoundError;
    if (errno==EFBIG || errno==ENOSPC || errno==EEXIST)return errno;
    return kAudioFileUnspecifiedError;
}

/* Audio payloads stay on disk. Only bounded headers, metadata and packet
 * indices are allocated, and offset reads never disturb a caller's cursor. */
static size_t readAt(int fd,void *out,size_t size,uint64_t offset) {
    size_t done=0;
    while (done<size) {
        ssize_t got=pread(fd,(uint8_t *)out+done,size-done,(off_t)(offset+done));
        if (got>0)done+=got;
        else if (got==0 || errno!=EINTR)break;
    }
    return done;
}
static size_t writeAt(int fd,const void *in,size_t size,uint64_t offset) {
    size_t done=0;
    while (done<size) {
        ssize_t wrote=pwrite(fd,(const uint8_t *)in+done,size-done,(off_t)(offset+done));
        if (wrote>0)done+=wrote;
        else if (wrote==0) {errno=EIO;break;}
        else if (errno!=EINTR)break;
    }
    return done;
}
static int readExact(AudioFileID f,void *out,size_t size,uint64_t offset) {
    return offset<=f->size && size<=f->size-offset && readAt(f->fd,out,size,offset)==size;
}
static int putWord(AudioFileID f,uint64_t offset,uint32_t word,int little) {
    uint8_t bytes[4];store32(bytes,word,little);
    return writeAt(f->fd,bytes,4,offset)==4;
}

static AudioFileID newFile(int fd,AudioFilePermissions permissions) {
    AudioFileID f=calloc(1,sizeof(*f));
    if (!f)return NULL;
    if (pthread_mutex_init(&f->lock,NULL)) {free(f);return NULL;}
    f->fd=fd;f->permissions=permissions;f->defer=1;
    f->dataIndex=f->commIndex=SIZE_MAX;
    return f;
}
static void releaseFile(AudioFileID f) {
    pthread_mutex_destroy(&f->lock);
    free(f->chunks);free(f->packets);free(f);
}
static int reserveChunks(AudioFileID f) {
    if (f->chunkCount<f->chunkCapacity)return 1;
    if (f->chunkCapacity>SIZE_MAX/(2*sizeof(Chunk)))return 0;
    size_t capacity=f->chunkCapacity?f->chunkCapacity*2:16;
    void *chunks=realloc(f->chunks,capacity*sizeof(Chunk));
    if (!chunks)return 0;
    f->chunks=chunks;f->chunkCapacity=capacity;
    return 1;
}
static int reservePackets(AudioFileID f,uint64_t count) {
    if (count<=f->packetCapacity)return 1;
    if (count>SIZE_MAX/sizeof(Packet))return 0;
    uint64_t capacity=f->packetCapacity?f->packetCapacity:128;
    while (capacity<count && capacity<=SIZE_MAX/(2*sizeof(Packet)))capacity*=2;
    if (capacity<count)capacity=count;
    void *packets=realloc(f->packets,(size_t)capacity*sizeof(Packet));
    if (!packets)return 0;
    f->packets=packets;f->packetCapacity=capacity;
    return 1;
}
static Chunk *findChunk(AudioFileID f,uint32_t id,uint32_t index) {
    for (size_t i=0;i<f->chunkCount;++i)
        if (f->chunks[i].id==id && index--==0)return f->chunks+i;
    return NULL;
}
static int variablePackets(AudioFileID f) {
    return !f->format.mBytesPerPacket || !f->format.mFramesPerPacket;
}
static uint64_t audioBytes(AudioFileID f) {
    return f->chunks[f->dataIndex].length;
}
static int writable(AudioFileID f) {return (f->permissions&kAudioFileWritePermission)!=0;}
static int tailData(AudioFileID f) {
    const Chunk *data=&f->chunks[f->dataIndex];
    uint64_t end=data->offset+data->length;
    if (f->type!=kAudioFileCAFType) {
        uint64_t payload=end-data->header-8;
        return end==f->size || (end+1==f->size && (payload&1));
    }
    // An end-of-file packet table can be relocated during the next append.
    const Chunk *table=findChunk(f,'pakt',0);
    return end==f->size || (table && table->header==end && table->offset+table->length==f->size);
}

static int pcmFormat(AudioStreamBasicDescription *asbd,unsigned flags) {
    if (asbd->mFramesPerPacket!=1 || asbd->mBytesPerPacket%asbd->mChannelsPerFrame)return 0;
    const uint32_t bytes=asbd->mBytesPerPacket/asbd->mChannelsPerFrame;
    const uint32_t bits=asbd->mBitsPerChannel;
    if (!bits || !bytes || bytes>8 || bits>8*bytes)return 0;
    if (flags&kAudioFormatFlagIsFloat) {
        if (bits!=8*bytes || (bits!=32 && bits!=64))return 0;
    } else if (bytes>4)return 0;
    asbd->mFormatFlags=flags | (bits==8*bytes?kAudioFormatFlagIsPacked:kAudioFormatFlagIsAlignedHigh);
    asbd->mBytesPerFrame=asbd->mBytesPerPacket;
    return 1;
}
static OSStatus readDescription(AudioFileID f,const Chunk *chunk) {
    uint8_t b[40];
    const uint64_t required=f->type==kAudioFileCAFType?32:f->type==kAudioFileWAVEType?16:f->type==kAudioFileAIFFType?18:22;
    const size_t size=(size_t)(chunk->length>sizeof(b)?sizeof(b):chunk->length);
    if (size<required || !readExact(f,b,size,chunk->offset))return kAudioFileInvalidFileError;
    AudioStreamBasicDescription *a=&f->format;
    unsigned flags=0;
    if (f->type==kAudioFileCAFType) {
        uint64_t rate=load64(b);memcpy(&a->mSampleRate,&rate,8);
        a->mFormatID=load32(b+8,0);a->mFormatFlags=load32(b+12,0);
        a->mBytesPerPacket=load32(b+16,0);a->mFramesPerPacket=load32(b+20,0);
        a->mChannelsPerFrame=load32(b+24,0);a->mBitsPerChannel=load32(b+28,0);
        flags=(a->mFormatFlags&1)?kAudioFormatFlagIsFloat:kAudioFormatFlagIsSignedInteger;
        if (!(a->mFormatFlags&2))flags|=kAudioFormatFlagIsBigEndian;
    } else if (f->type==kAudioFileWAVEType) {
        uint16_t tag=load16(b,f->little);
        a->mChannelsPerFrame=load16(b+2,f->little);a->mSampleRate=load32(b+4,f->little);
        a->mBytesPerPacket=load16(b+12,f->little);a->mBitsPerChannel=load16(b+14,f->little);
        if (tag==0xfffe && size>=40 && load16(b+16,f->little)>=22) {
            uint16_t bits=load16(b+18,f->little);
            if (bits)a->mBitsPerChannel=bits;
            tag=load16(b+24,f->little);
        }
        if (tag!=1 && tag!=3)return kAudioFileUnsupportedDataFormatError;
        a->mFormatID=kAudioFormatLinearPCM;a->mFramesPerPacket=1;
        flags=tag==3?kAudioFormatFlagIsFloat:a->mBitsPerChannel==8?0:kAudioFormatFlagIsSignedInteger;
        if (!f->little)flags|=kAudioFormatFlagIsBigEndian;
    } else {
        unsigned exponent=load16(b+8,0);
        uint64_t mantissa=load64(b+10);
        if ((exponent&0x8000) || !(mantissa>>63))return kAudioFileInvalidFileError;
        a->mSampleRate=ldexp((double)mantissa,(int)exponent-16446);
        a->mChannelsPerFrame=load16(b,0);a->mBitsPerChannel=load16(b+6,0);
        a->mFormatID=kAudioFormatLinearPCM;a->mFramesPerPacket=1;
        a->mBytesPerPacket=a->mChannelsPerFrame*((a->mBitsPerChannel+7)/8);
        flags=kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsBigEndian;
        if (f->type==kAudioFileAIFCType) {
            uint32_t codec=load32(b+18,0);
            if (codec=='sowt')flags&=~kAudioFormatFlagIsBigEndian;
            else if (codec=='fl32' || codec=='FL32' || codec=='fl64' || codec=='FL64')
                flags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsBigEndian;
            else if (codec!='NONE' && codec!='twos')return kAudioFileUnsupportedDataFormatError;
        }
    }
    if (!isfinite(a->mSampleRate) || a->mSampleRate<=0 || !a->mChannelsPerFrame || !a->mFormatID)
        return kAudioFileInvalidFileError;
    if (a->mFormatID==kAudioFormatLinearPCM && !pcmFormat(a,flags))return kAudioFileUnsupportedDataFormatError;
    return 0;
}

typedef struct { AudioFileID file; uint64_t next,end; uint8_t bytes[8192]; size_t cursor,count; } PacketInput;
static int packetInteger(PacketInput *p,uint32_t *result) {
    uint32_t value=0;
    for (unsigned i=0;i<5;++i) {
        if (p->cursor==p->count) {
            uint64_t length=p->end-p->next;
            p->count=(size_t)(length<sizeof(p->bytes)?length:sizeof(p->bytes));p->cursor=0;
            if (!p->count || !readExact(p->file,p->bytes,p->count,p->next))return 0;
            p->next+=p->count;
        }
        unsigned ch=p->bytes[p->cursor++];
        if (value>(UINT32_MAX>>7))return 0;
        value=(value<<7)|(ch&127);
        if (!(ch&128)) {*result=value;return 1;}
    }
    return 0;
}
static OSStatus readPacketTable(AudioFileID f) {
    Chunk *chunk=findChunk(f,'pakt',0);
    uint64_t bytes=audioBytes(f),offset=0,frames=0;
    const unsigned bpp=f->format.mBytesPerPacket,fpp=f->format.mFramesPerPacket;
    int variable=variablePackets(f);
    if (!chunk) {
        if (variable || bytes%bpp)return kAudioFileInvalidFileError;
        f->packetCount=bytes/bpp;f->maxPacket=bpp;
        if (__builtin_mul_overflow(f->packetCount,(uint64_t)fpp,&f->frames))return kAudioFileInvalidFileError;
        return 0;
    }
    uint8_t header[24];
    if (chunk->length<sizeof(header) || !readExact(f,header,sizeof(header),chunk->offset))return kAudioFileInvalidFileError;
    const uint64_t count=load64(header), valid=load64(header+8);
    const uint32_t priming=load32(header+16,0),remainder=load32(header+20,0);
    if (valid>INT64_MAX || priming>INT32_MAX || remainder>INT32_MAX)return kAudioFileInvalidFileError;
    f->packetTable=(AudioFilePacketTableInfo){(int64_t)valid,(int32_t)priming,(int32_t)remainder};
    f->packetTableSet=1;
    if (!variable) {
        if (bytes%bpp)return kAudioFileInvalidFileError;
        f->packetCount=bytes/bpp;f->maxPacket=bpp;
        if (__builtin_mul_overflow(f->packetCount,(uint64_t)fpp,&frames))return kAudioFileInvalidFileError;
    } else {
        unsigned fields=(bpp==0)+(fpp==0);
        if (count>(chunk->length-sizeof(header))/fields)return kAudioFileInvalidFileError;
        if (!reservePackets(f,count))return -108;
        PacketInput input={.file=f,.next=chunk->offset+sizeof(header),.end=chunk->offset+chunk->length};
        for (uint64_t i=0;i<count;++i) {
            uint32_t size=bpp,realFrames=fpp;
            if ((!bpp && !packetInteger(&input,&size)) || (!fpp && !packetInteger(&input,&realFrames)) ||
                !size || !realFrames || size>bytes-offset || __builtin_add_overflow(frames,realFrames,&frames))
                return kAudioFileInvalidFileError;
            f->packets[i]=(Packet){offset,size,realFrames};offset+=size;
            if (size>f->maxPacket)f->maxPacket=size;
        }
        if (offset!=bytes)return kAudioFileInvalidFileError;
        f->packetCount=count;
    }
    if (valid+(uint64_t)priming+remainder>frames)return kAudioFileInvalidFileError;
    f->frames=frames;
    return 0;
}

static OSStatus scanFile(AudioFileID f) {
    uint8_t header[12];
    if (!readExact(f,header,8,0))return kAudioFileInvalidFileError;
    uint64_t begin,end=f->size;
    uint32_t form=load32(header,0);
    if (form=='caff') {
        if (load16(header+4,0)!=1)return kAudioFileUnsupportedFileTypeError;
        f->type=kAudioFileCAFType;begin=8;
    } else {
        if (!readExact(f,header,12,0))return kAudioFileInvalidFileError;
        uint32_t kind=load32(header+8,0);
        if ((form=='RIFF' || form=='RIFX') && kind=='WAVE') {
            f->type=kAudioFileWAVEType;f->little=form=='RIFF';
        } else if (form=='FORM' && (kind=='AIFF' || kind=='AIFC'))f->type=kind;
        else return kAudioFileUnsupportedFileTypeError;
        end=8+(uint64_t)load32(header+4,f->little);begin=12;
        if (end>f->size || end<begin)return kAudioFileInvalidFileError;
    }
    const int caf=f->type==kAudioFileCAFType;
    const int wave=f->type==kAudioFileWAVEType;
    const unsigned headerSize=caf?12:8;
    const uint32_t description=caf?'desc':wave?'fmt ':'COMM',dataID=caf||wave?'data':'SSND';
    for (uint64_t at=begin;at<end;) {
        if (end-at<headerSize || !readExact(f,header,headerSize,at))return kAudioFileInvalidFileError;
        const uint32_t id=load32(header,0);
        if (caf && at==begin && id!=description)return kAudioFileInvalidFileError;
        uint64_t length=caf?load64(header+4):load32(header+4,f->little),payload=at+headerSize;
        if (caf && id==dataID && length==UINT64_MAX) {f->unboundedData=1;length=end-payload;}
        uint64_t padding=caf?0:length&1;
        if (length>end-payload || padding>end-payload-length)return kAudioFileInvalidFileError;
        if (!reserveChunks(f))return -108;
        Chunk *chunk=&f->chunks[f->chunkCount];*chunk=(Chunk){id,at,payload,length};
        if (id==description) {
            if (f->commIndex!=SIZE_MAX)return kAudioFileInvalidFileError;
            OSStatus status=readDescription(f,chunk);
            if (status)return status;
            f->commIndex=f->chunkCount;
        } else if (id==dataID) {
            if (f->dataIndex!=SIZE_MAX)return kAudioFileInvalidFileError;
            unsigned prefix=caf?4:wave?0:8;
            if (length<prefix)return kAudioFileInvalidFileError;
            if (caf) {
                if (!readExact(f,header,4,payload))return kAudioFileInvalidFileError;
                f->edits=load32(header,0);
            }
            if (!caf && !wave) {
                if (!readExact(f,header,8,payload) || load32(header,0)>length-prefix)return kAudioFileInvalidFileError;
                prefix+=load32(header,0);
            }
            chunk->offset+=prefix;chunk->length-=prefix;f->dataIndex=f->chunkCount;
        }
        ++f->chunkCount;at=payload+length+padding;
    }
    if (f->dataIndex==SIZE_MAX || f->commIndex==SIZE_MAX)return kAudioFileInvalidFileError;
    return readPacketTable(f);
}

OSStatus AudioFileOpenURL(CFURLRef url,AudioFilePermissions permissions,AudioFileTypeID hint,AudioFileID *out) {
    (void)hint;
    if (!out)return -50;
    *out=NULL;
    if (!url || !CFURLGetString(url) || !permissions || (permissions&~3))return -50;
    char path[PATH_MAX];
    CFURLRef fileURL=CFURLCreateFilePathURL(NULL,url,NULL);
    int valid=fileURL && CFURLGetFileSystemRepresentation(fileURL,1,(UInt8 *)path,sizeof(path));
    CFRelease(fileURL);
    if (!valid)return -50;
    int fd=open(path,O_CLOEXEC|((permissions&kAudioFileWritePermission)?O_RDWR:O_RDONLY));
    if (fd<0)return ioError();
    struct stat st;
    if (fstat(fd,&st) || !S_ISREG(st.st_mode) || st.st_size<0) {close(fd);return kAudioFileInvalidFileError;}
    AudioFileID f=newFile(fd,permissions);
    if (!f) {close(fd);return -108;}
    f->size=(uint64_t)st.st_size;
    OSStatus status=scanFile(f);
    if (status) {close(fd);releaseFile(f);return status;}
    *out=f;
    return 0;
}

static OSStatus initializeFormat(AudioFileID f,const AudioStreamBasicDescription *format) {
    if (!format || !isfinite(format->mSampleRate) || format->mSampleRate<=0 ||
        !format->mChannelsPerFrame || !format->mFormatID)return -50;
    f->format=*format;
    f->maxPacket=format->mBytesPerPacket;
    if (format->mFormatID!=kAudioFormatLinearPCM)
        return f->type==kAudioFileCAFType?0:kAudioFileUnsupportedDataFormatError;
    unsigned flags=format->mFormatFlags;
    if (flags&kAudioFormatFlagIsNonInterleaved ||
        !pcmFormat(&f->format,flags&(kAudioFormatFlagIsFloat|kAudioFormatFlagIsBigEndian|kAudioFormatFlagIsSignedInteger)) ||
        (format->mBytesPerFrame && format->mBytesPerFrame!=format->mBytesPerPacket))return kAudioFileUnsupportedDataFormatError;
    unsigned bits=format->mBitsPerChannel,bpp=format->mBytesPerPacket;
    int big=(flags&kAudioFormatFlagIsBigEndian)!=0,real=(flags&kAudioFormatFlagIsFloat)!=0;
    int sign=(flags&kAudioFormatFlagIsSignedInteger)!=0;
    if (f->type==kAudioFileWAVEType && (big || format->mChannelsPerFrame>UINT16_MAX || bpp>UINT16_MAX ||
        format->mSampleRate<1 || format->mSampleRate*bpp>UINT32_MAX ||
        format->mSampleRate!=(uint32_t)format->mSampleRate || bits*format->mChannelsPerFrame!=bpp*8 ||
        (!real && sign!=(bits!=8))))return kAudioFileUnsupportedDataFormatError;
    if ((f->type==kAudioFileAIFFType || f->type==kAudioFileAIFCType) &&
        (format->mChannelsPerFrame>UINT16_MAX || bpp!=format->mChannelsPerFrame*((bits+7)/8) ||
         (!real&&!sign) || (real&&!big) || (f->type==kAudioFileAIFFType && (real||!big))))
        return kAudioFileUnsupportedDataFormatError;
    if (f->type==kAudioFileCAFType && !real && !sign)return kAudioFileUnsupportedDataFormatError;
    return 0;
}

static OSStatus writeNewHeader(AudioFileID f,AudioFileFlags flags) {
    uint8_t buffer[4096]={0};
    unsigned pos,headerSize,prefix,dataID;
    const AudioStreamBasicDescription *a=&f->format;
    if (f->type==kAudioFileCAFType) {
        memcpy(buffer,"caff\0\1\0\0desc",12);store64(buffer+12,32);
        uint64_t rate;memcpy(&rate,&a->mSampleRate,8);store64(buffer+20,rate);
        store32(buffer+28,a->mFormatID,0);
        uint32_t formatFlags=a->mFormatFlags;
        if (a->mFormatID==kAudioFormatLinearPCM)
            formatFlags=((formatFlags&kAudioFormatFlagIsFloat)?1:0)|((formatFlags&kAudioFormatFlagIsBigEndian)?0:2);
        store32(buffer+32,formatFlags,0);store32(buffer+36,a->mBytesPerPacket,0);
        store32(buffer+40,a->mFramesPerPacket,0);store32(buffer+44,a->mChannelsPerFrame,0);
        store32(buffer+48,a->mBitsPerChannel,0);
        f->chunks[0]=(Chunk){'desc',8,20,32};pos=52;headerSize=12;prefix=4;dataID='data';
    } else if (f->type==kAudioFileWAVEType) {
        f->little=1;
        memcpy(buffer,"RIFF\0\0\0\0WAVEfmt ",16);store32(buffer+16,16,1);
        store16(buffer+20,(a->mFormatFlags&kAudioFormatFlagIsFloat)?3:1,1);
        store16(buffer+22,a->mChannelsPerFrame,1);store32(buffer+24,(uint32_t)a->mSampleRate,1);
        store32(buffer+28,(uint32_t)a->mSampleRate*a->mBytesPerPacket,1);
        store16(buffer+32,a->mBytesPerPacket,1);store16(buffer+34,a->mBitsPerChannel,1);
        f->chunks[0]=(Chunk){'fmt ',12,20,16};pos=36;headerSize=8;prefix=0;dataID='data';
    } else {
        const int aifc=f->type==kAudioFileAIFCType;
        memcpy(buffer,"FORM\0\0\0\0",8);store32(buffer+8,f->type,0);pos=12;
        if (aifc){memcpy(buffer+pos,"FVER",4);store32(buffer+pos+4,4,0);store32(buffer+pos+8,0xa2805140,0);pos+=12;}
        uint32_t length=aifc?24:18;
        memcpy(buffer+pos,"COMM",4);store32(buffer+pos+4,length,0);
        store16(buffer+pos+8,a->mChannelsPerFrame,0);store16(buffer+pos+14,a->mBitsPerChannel,0);
        int exponent;double fraction=frexp(a->mSampleRate,&exponent);
        store16(buffer+pos+16,(uint16_t)(exponent+16382),0);
        store64(buffer+pos+18,(uint64_t)ldexp(fraction,64));
        if (aifc) {
            unsigned format=a->mFormatFlags;
            uint32_t codec=format&kAudioFormatFlagIsFloat?(a->mBitsPerChannel==64?'fl64':'fl32'):
                (format&kAudioFormatFlagIsBigEndian?'NONE':'sowt');
            store32(buffer+pos+26,codec,0);
        }
        f->chunks[0]=(Chunk){'COMM',pos,pos+8,length};pos+=8+length;
        headerSize=8;prefix=8;dataID='SSND';
    }
    f->commIndex=0;f->chunkCount=1;
    if (!(flags&kAudioFileFlags_DontPageAlignAudioData)) {
        unsigned pad=4096-pos-2*headerSize-prefix,id=f->type==kAudioFileCAFType?'free':'JUNK';
        store32(buffer+pos,id,0);
        if (headerSize==12)store64(buffer+pos+4,pad);else store32(buffer+pos+4,pad,f->little);
        f->chunks[f->chunkCount++]=(Chunk){id,pos,pos+headerSize,pad};
        pos+=headerSize+pad;
    }
    store32(buffer+pos,dataID,0);
    if (headerSize==12)store64(buffer+pos+4,prefix);else store32(buffer+pos+4,prefix,f->little);
    f->dataIndex=f->chunkCount;
    f->chunks[f->chunkCount++]=(Chunk){dataID,pos,pos+headerSize+prefix,0};
    f->size=pos+headerSize+prefix;
    if (headerSize==8)store32(buffer+4,(uint32_t)f->size-8,f->little);
    return writeAt(f->fd,buffer,(size_t)f->size,0)==f->size?0:ioError();
}

OSStatus AudioFileCreateWithURL(CFURLRef url,AudioFileTypeID type,const AudioStreamBasicDescription *format,
                                AudioFileFlags flags,AudioFileID *out) {
    if (!out)return -50;
    *out=NULL;
    if (flags&~3u || !url)return -50;
    if (type!=kAudioFileCAFType && type!=kAudioFileWAVEType && type!=kAudioFileAIFFType && type!=kAudioFileAIFCType)
        return kAudioFileUnsupportedFileTypeError;
    char path[PATH_MAX];
    CFURLRef fileURL=CFURLCreateFilePathURL(NULL,url,NULL);
    int valid=fileURL && CFURLGetFileSystemRepresentation(fileURL,1,(UInt8 *)path,sizeof(path));
    CFRelease(fileURL);
    if (!valid)return -50;
    AudioFileID f=newFile(-1,kAudioFileReadWritePermission);
    if (!f)return -108;
    f->type=type;
    OSStatus status=initializeFormat(f,format);
    if (status || !reserveChunks(f)) {releaseFile(f);return status?status:-108;}
    f->fd=open(path,O_RDWR|O_CREAT|O_CLOEXEC|((flags&kAudioFileFlags_EraseFile)?O_TRUNC:O_EXCL),0666);
    if (f->fd<0) {status=ioError();releaseFile(f);return status;}
    status=writeNewHeader(f,flags);
    if (status) {close(f->fd);releaseFile(f);return status;}
    *out=f;
    return 0;
}

static uint64_t chunkEnd(AudioFileID f,const Chunk *chunk) {
    uint64_t end=chunk->offset+chunk->length;
    return end+(f->type!=kAudioFileCAFType && ((end-chunk->header-8)&1));
}
static int ownedChunk(AudioFileID f,uint32_t id) {
    return id==f->chunks[f->commIndex].id || id==f->chunks[f->dataIndex].id ||
           id=='free' || id=='JUNK' || id=='FVER' || id=='pakt';
}
static int writeChunkHeader(AudioFileID f,uint64_t offset,uint32_t id,uint64_t length) {
    uint8_t header[12];store32(header,id,0);
    if (f->type==kAudioFileCAFType) {
        store64(header+4,length);
        return writeAt(f->fd,header,12,offset)==12;
    }
    if (length>UINT32_MAX || offset>UINT32_MAX || length+(length&1)>UINT32_MAX-offset) {
        errno=EFBIG;return 0;
    }
    store32(header+4,(uint32_t)length,f->little);
    return writeAt(f->fd,header,8,offset)==8;
}

static OSStatus syncHeaders(AudioFileID f) {
    Chunk *data=&f->chunks[f->dataIndex];
    unsigned head=f->type==kAudioFileCAFType?12:8;
    uint64_t length=data->offset-data->header-head+data->length;
    if (f->type==kAudioFileCAFType) {
        if (!writeChunkHeader(f,data->header,data->id,length) || !putWord(f,data->offset-4,(uint32_t)f->edits,0))
            return ioError();
        f->unboundedData=0;
    } else {
        if (!writeChunkHeader(f,data->header,data->id,length) || !putWord(f,4,(uint32_t)(f->size-8),f->little))
            return ioError();
        if (f->type!=kAudioFileWAVEType && !putWord(f,f->chunks[f->commIndex].offset+2,(uint32_t)f->frames,0))
            return ioError();
    }
    return 0;
}

static OSStatus makeChunkFree(AudioFileID f,Chunk *chunk) {
    const uint32_t id=f->type==kAudioFileCAFType?'free':'JUNK';
    if (!putWord(f,chunk->header,id,0))return ioError();
    chunk->id=id;
    return 0;
}

static OSStatus storeChunk(AudioFileID f,uint32_t id,uint32_t index,const void *bytes,uint32_t length) {
    if (!id || (length && !bytes))return -50;
    Chunk *old=NULL;
    size_t oldIndex=SIZE_MAX;
    uint32_t occurrences=0;
    for (size_t i=0;i<f->chunkCount;++i)if (f->chunks[i].id==id) {
        if (occurrences==index){old=f->chunks+i;oldIndex=i;break;}
        ++occurrences;
    }
    if (!old && occurrences!=index)return kAudioFileInvalidChunkError;
    if (old && old->length==length)
        return writeAt(f->fd,bytes,length,old->offset)==length?0:ioError();
    if (f->unboundedData) {
        OSStatus status=syncHeaders(f);
        if (status)return status;
    }
    const uint64_t prefix=f->type==kAudioFileCAFType?12:8;
    const uint64_t pad=prefix==8?(length&1):0;
    const uint64_t total=prefix+length+pad;
    uint64_t header=f->size;
    size_t useIndex=SIZE_MAX;
    for (size_t i=0;i<f->chunkCount;++i) {
        Chunk *chunk=&f->chunks[i];
        if (chunk->id!='free' && chunk->id!='JUNK')continue;
        uint64_t available=chunkEnd(f,chunk)-chunk->header;
        if (available==total || (available>=total+prefix && chunk->length<=INT64_MAX)) {
            header=chunk->header;useIndex=i;break;
        }
    }
    if (header>INT64_MAX-total || (prefix==8 && header+total-8>UINT32_MAX))
        return kAudioFileDoesNotAllow64BitDataSizeError;
    if (!reserveChunks(f))return -108;
    old=oldIndex==SIZE_MAX?NULL:f->chunks+oldIndex;
    const uint64_t offset=header+prefix;
    if (writeAt(f->fd,bytes,length,offset)!=length || (pad && writeAt(f->fd,"",1,offset+length)!=1)) {
        OSStatus status=ioError();
        if (useIndex==SIZE_MAX)(void)ftruncate(f->fd,(off_t)f->size);
        return status;
    }
    if (useIndex!=SIZE_MAX) {
        Chunk freeChunk=f->chunks[useIndex];
        uint64_t remaining=chunkEnd(f,&freeChunk)-header-total;
        if (remaining && !writeChunkHeader(f,header+total,freeChunk.id,remaining-prefix))return ioError();
        if (!writeChunkHeader(f,header,id,length))return ioError();
        f->chunks[useIndex]=(Chunk){id,header,offset,length};
        if (remaining)f->chunks[f->chunkCount++]=(Chunk){freeChunk.id,header+total,header+total+prefix,remaining-prefix};
    } else {
        if (!writeChunkHeader(f,header,id,length)) {
            OSStatus status=ioError();(void)ftruncate(f->fd,(off_t)f->size);return status;
        }
        f->size=header+total;
        f->chunks[f->chunkCount++]=(Chunk){id,header,offset,length};
    }
    if (old) {
        OSStatus status=makeChunkFree(f,old);
        if (status)return status;
    }
    if (prefix==8 && !putWord(f,4,(uint32_t)(f->size-8),f->little))return ioError();
    return 0;
}

static unsigned packetBytes(uint32_t value,uint8_t *out) {
    unsigned shift=0;
    while (shift<28 && value>>(shift+7))shift+=7;
    unsigned length=0;
    while (shift) {out[length++]=(uint8_t)((value>>shift)|128);shift-=7;}
    out[length++]=(uint8_t)(value&127);
    return length;
}
static OSStatus savePacketTable(AudioFileID f) {
    if (f->type!=kAudioFileCAFType || (!f->packetTableSet && !variablePackets(f)))return 0;
    const int sizes=f->format.mBytesPerPacket==0,frames=f->format.mFramesPerPacket==0;
    const unsigned scale=5*(sizes+frames);
    if (scale && f->packetCount>(UINT32_MAX-24)/scale)return kAudioFileDoesNotAllow64BitDataSizeError;
    const uint32_t capacity=24+(scale?(uint32_t)f->packetCount*scale:0);
    uint8_t local[24],*buffer=capacity==24?local:malloc(capacity);
    if (!buffer)return -108;
    uint64_t valid=f->packetTableSet?(uint64_t)f->packetTable.mNumberValidFrames:f->frames;
    if (valid>INT64_MAX || valid+(uint64_t)f->packetTable.mPrimingFrames+f->packetTable.mRemainderFrames>f->frames) {
        if (buffer!=local)free(buffer);
        return kAudioFileInvalidFileError;
    }
    store64(buffer,scale?f->packetCount:0);store64(buffer+8,valid);
    store32(buffer+16,(uint32_t)f->packetTable.mPrimingFrames,0);
    store32(buffer+20,(uint32_t)f->packetTable.mRemainderFrames,0);
    uint32_t written=24;
    for (uint64_t i=0;scale && i<f->packetCount;++i) {
        if (sizes)written+=packetBytes(f->packets[i].size,buffer+written);
        if (frames)written+=packetBytes(f->packets[i].frames,buffer+written);
    }
    OSStatus status=storeChunk(f,'pakt',0,buffer,written);
    if (buffer!=local)free(buffer);
    return status;
}

OSStatus AudioFileClose(AudioFileID f) {
    if (!f)return kAudioFileNotOpenError;
    pthread_mutex_lock(&f->lock);
    OSStatus status=0;
    if (writable(f) && f->dirty) {
        status=syncHeaders(f);
        if (!status)status=savePacketTable(f);
    }
    if (close(f->fd) && !status)status=ioError();
    pthread_mutex_unlock(&f->lock);
    releaseFile(f);
    return status;
}

static OSStatus writeAudio(AudioFileID f,uint64_t offset,UInt32 *count,const void *input) {
    Chunk *data=&f->chunks[f->dataIndex];
    uint32_t length=*count;
    *count=0;
    if (!length)return 0;
    if (!input)return -50;
    if (!writable(f))return kAudioFilePermissionsError;
    if (offset>data->length)return kAudioFilePositionError;
    if (length>(uint64_t)INT64_MAX-data->offset-offset)return kAudioFileDoesNotAllow64BitDataSizeError;
    uint64_t newEnd=data->offset+offset+length;
    if (f->type!=kAudioFileCAFType && (newEnd+(newEnd&1)-8)>UINT32_MAX)
        return kAudioFileDoesNotAllow64BitDataSizeError;
    if (offset+length>data->length) {
        if (!tailData(f))return kAudioFileNotOptimizedError;
        if (f->type==kAudioFileCAFType && data->offset+data->length<f->size) {
            Chunk *table=findChunk(f,'pakt',0);
            if (ftruncate(f->fd,(off_t)table->header))return ioError();
            f->size=table->header;table->id=0;f->dirty=1;
        }
    }
    size_t written=writeAt(f->fd,input,length,data->offset+offset);
    OSStatus status=written==length?0:ioError();
    *count=(UInt32)written;
    if (written) {
        f->dirty=1;
        if (f->type==kAudioFileCAFType)++f->edits;
        if (offset+written>data->length) {
            data->length=offset+written;
            f->size=data->offset+data->length;
            if (f->type!=kAudioFileCAFType && (data->length&1)) {
                if (writeAt(f->fd,"",1,f->size)==1)++f->size;
                else if (!status)status=ioError();
            }
        }
    }
    return status;
}

static OSStatus updateFixedFrames(AudioFileID f) {
    uint64_t bytes=audioBytes(f);
    f->packetCount=bytes/f->format.mBytesPerPacket;
    UInt32 missing=(UInt32)(bytes%f->format.mBytesPerPacket);
    if (missing) {
        Chunk *data=&f->chunks[f->dataIndex];
        if (data->offset+data->length!=f->size && !tailData(f))return kAudioFilePositionError;
        data->length-=missing;f->size=data->offset+data->length;
        if (ftruncate(f->fd,(off_t)f->size))return ioError();
        if (f->type!=kAudioFileCAFType && ((f->size-data->header-8)&1)) {
            if (writeAt(f->fd,"",1,f->size)!=1)return ioError();
            ++f->size;
        }
    }
    if (__builtin_mul_overflow(f->packetCount,(uint64_t)f->format.mFramesPerPacket,&f->frames))
        return kAudioFileDoesNotAllow64BitDataSizeError;
    return !f->defer && f->dirty?syncHeaders(f):0;
}

OSStatus AudioFileWriteBytes(AudioFileID f,Boolean cache,int64_t offset,UInt32 *count,const void *input) {
    (void)cache;
    if (!f)return kAudioFileNotOpenError;
    if (!count || offset<0)return -50;
    pthread_mutex_lock(&f->lock);
    OSStatus status;
    if (variablePackets(f)) {*count=0;status=kAudioFileOperationNotSupportedError;}
    else if ((uint64_t)offset%f->format.mBytesPerPacket || *count%f->format.mBytesPerPacket) {
        *count=0;status=kAudioFilePositionError;
    } else {
        status=writeAudio(f,(uint64_t)offset,count,input);
        OSStatus headers=updateFixedFrames(f);
        if (!status)status=headers;
    }
    pthread_mutex_unlock(&f->lock);
    return status;
}
OSStatus AudioFileReadBytes(AudioFileID f,Boolean cache,int64_t offset,UInt32 *count,void *buffer) {
    (void)cache;
    if (!f)return kAudioFileNotOpenError;
    if (!count || offset<0 || (*count && !buffer))return -50;
    pthread_mutex_lock(&f->lock);
    const Chunk *audio=&f->chunks[f->dataIndex];
    uint64_t remaining=(uint64_t)offset<audio->length?audio->length-offset:0;
    UInt32 requested=*count,wanted=remaining<requested?(UInt32)remaining:requested;
    OSStatus status;
    if (f->permissions&kAudioFileReadPermission) {
        *count=(UInt32)readAt(f->fd,buffer,wanted,audio->offset+(uint64_t)offset);
        status=*count<wanted?ioError():wanted<requested?kAudioFileEndOfFileError:0;
    } else {
        *count=0;status=kAudioFilePermissionsError;
    }
    pthread_mutex_unlock(&f->lock);
    return status;
}

OSStatus AudioFileReadPacketData(AudioFileID f,Boolean cache,UInt32 *byteCount,AudioStreamPacketDescription *descriptions,
                                 int64_t start,UInt32 *packetCount,void *buffer) {
    (void)cache;
    if (!f)return kAudioFileNotOpenError;
    if (!byteCount || !packetCount || start<0 || (*byteCount && !buffer))return -50;
    const UInt32 requested=*packetCount,capacity=*byteCount;
    *byteCount=0;*packetCount=0;
    pthread_mutex_lock(&f->lock);
    OSStatus status=0;
    if (!(f->permissions&kAudioFileReadPermission))status=kAudioFilePermissionsError;
    else if ((uint64_t)start>f->packetCount)status=kAudioFileInvalidPacketOffsetError;
    else {
        uint64_t left=f->packetCount-start;
        const UInt32 wanted=left<requested?(UInt32)left:requested;
        const uint64_t data=f->chunks[f->dataIndex].offset;
        if (!variablePackets(f)) {
            UInt32 bpp=f->format.mBytesPerPacket,amount=capacity/bpp;
            if (amount>wanted)amount=wanted;
            *byteCount=(UInt32)readAt(f->fd,buffer,amount*bpp,data+(uint64_t)start*bpp);
            *packetCount=*byteCount/bpp;
            if (*packetCount<amount)status=ioError();
        } else {
            for (UInt32 i=0;i<wanted;++i) {
                Packet info=f->packets[start+i];
                if (info.size>capacity-*byteCount)break;
                if (readAt(f->fd,(uint8_t *)buffer+*byteCount,info.size,data+info.offset)!=info.size) {
                    status=ioError();break;
                }
                if (descriptions)descriptions[i]=(AudioStreamPacketDescription){*byteCount,
                    f->format.mFramesPerPacket?0:info.frames,info.size};
                *byteCount+=info.size;++*packetCount;
            }
        }
        if (!status && wanted<requested && *packetCount==wanted)status=kAudioFileEndOfFileError;
    }
    pthread_mutex_unlock(&f->lock);
    return status;
}

static OSStatus writeVariablePackets(AudioFileID f,UInt32 bytes,const AudioStreamPacketDescription *descriptions,
                                     uint64_t start,UInt32 *packets,const void *buffer) {
    const UInt32 count=*packets;
    *packets=0;
    if (start!=f->packetCount)return kAudioFileInvalidPacketOffsetError;
    if (!count)return 0;
    if (!descriptions || !buffer)return -50;
    if (start>UINT64_MAX-count || !reservePackets(f,start+count))return -108;
    uint64_t offset=0,totalFrames=f->frames;
    for (UInt32 i=0;i<count;++i) {
        const AudioStreamPacketDescription *p=descriptions+i;
        UInt32 frames=f->format.mFramesPerPacket?f->format.mFramesPerPacket:p->mVariableFramesInPacket;
        if (p->mStartOffset<0 || (uint64_t)p->mStartOffset!=offset || !p->mDataByteSize || !frames ||
            p->mDataByteSize>bytes-offset || (f->format.mBytesPerPacket && p->mDataByteSize!=f->format.mBytesPerPacket) ||
            __builtin_add_overflow(totalFrames,frames,&totalFrames))return kAudioFileInvalidPacketOffsetError;
        offset+=p->mDataByteSize;
    }
    const uint64_t previous=audioBytes(f);
    UInt32 written=(UInt32)offset;
    OSStatus status=writeAudio(f,previous,&written,buffer);
    offset=0;
    for (UInt32 i=0;i<count;++i) {
        const AudioStreamPacketDescription *p=descriptions+i;
        if (p->mDataByteSize>written-offset)break;
        UInt32 frames=f->format.mFramesPerPacket?f->format.mFramesPerPacket:p->mVariableFramesInPacket;
        f->packets[f->packetCount++]=(Packet){previous+offset,p->mDataByteSize,frames};
        offset+=p->mDataByteSize;f->frames+=frames;
        if (p->mDataByteSize>f->maxPacket)f->maxPacket=p->mDataByteSize;
        ++*packets;
    }
    if (offset<written) {
        Chunk *data=&f->chunks[f->dataIndex];
        data->length=previous+offset;f->size=data->offset+data->length;
        if (ftruncate(f->fd,(off_t)f->size) && !status)status=ioError();
    }
    if (!status && !f->defer && f->dirty) {
        status=syncHeaders(f);
        if (!status)status=savePacketTable(f);
    }
    return status;
}

OSStatus AudioFileWritePackets(AudioFileID f,Boolean cache,UInt32 bytes,const AudioStreamPacketDescription *descriptions,
                               int64_t start,UInt32 *packets,const void *buffer) {
    if (!f)return kAudioFileNotOpenError;
    if (!packets || start<0)return -50;
    pthread_mutex_lock(&f->lock);
    OSStatus status;
    if (variablePackets(f))status=writeVariablePackets(f,bytes,descriptions,start,packets,buffer);
    else {
        const UInt32 bpp=f->format.mBytesPerPacket;
        UInt32 count=*packets;
        if ((uint64_t)start>f->packetCount || count>bytes/bpp) {
            *packets=0;status=kAudioFileInvalidPacketOffsetError;
        } else {
            UInt32 size=count*bpp;
            status=writeAudio(f,(uint64_t)start*bpp,&size,buffer);
            *packets=size/bpp;
            OSStatus headers=updateFixedFrames(f);
            if (!status)status=headers;
        }
    }
    pthread_mutex_unlock(&f->lock);
    (void)cache;
    return status;
}

OSStatus AudioFileCountUserData(AudioFileID f,UInt32 id,UInt32 *out) {
    if (!f)return kAudioFileNotOpenError;
    if (!out)return -50;
    pthread_mutex_lock(&f->lock);
    *out=0;
    if (!ownedChunk(f,id))for (size_t i=0;i<f->chunkCount;++i)if (f->chunks[i].id==id)++*out;
    pthread_mutex_unlock(&f->lock);
    return 0;
}
OSStatus AudioFileGetUserDataSize(AudioFileID f,UInt32 id,UInt32 index,UInt32 *size) {
    if (!f)return kAudioFileNotOpenError;
    if (!size)return -50;
    pthread_mutex_lock(&f->lock);
    const Chunk *chunk=ownedChunk(f,id)?NULL:findChunk(f,id,index);
    OSStatus status=!chunk?kAudioFileInvalidChunkError:chunk->length>UINT32_MAX?kAudioFileDoesNotAllow64BitDataSizeError:0;
    *size=status?0:(UInt32)chunk->length;
    pthread_mutex_unlock(&f->lock);
    return status;
}
OSStatus AudioFileGetUserData(AudioFileID f,UInt32 id,UInt32 index,UInt32 *size,void *data) {
    if (!f)return kAudioFileNotOpenError;
    if (!size || (*size && !data))return -50;
    pthread_mutex_lock(&f->lock);
    const Chunk *chunk=ownedChunk(f,id)?NULL:findChunk(f,id,index);
    OSStatus status=kAudioFileInvalidChunkError;
    if (chunk) {
        UInt32 length=chunk->length<*size?(UInt32)chunk->length:*size;
        *size=(UInt32)readAt(f->fd,data,length,chunk->offset);
        status=*size==length?0:ioError();
    } else *size=0;
    pthread_mutex_unlock(&f->lock);
    return status;
}
OSStatus AudioFileSetUserData(AudioFileID f,UInt32 id,UInt32 index,UInt32 length,const void *data) {
    if (!f)return kAudioFileNotOpenError;
    pthread_mutex_lock(&f->lock);
    OSStatus status=!writable(f)?kAudioFilePermissionsError:ownedChunk(f,id)?kAudioFileInvalidChunkError:
        storeChunk(f,id,index,data,length);
    pthread_mutex_unlock(&f->lock);
    return status;
}
OSStatus AudioFileRemoveUserData(AudioFileID f,UInt32 id,UInt32 index) {
    if (!f)return kAudioFileNotOpenError;
    pthread_mutex_lock(&f->lock);
    Chunk *chunk=ownedChunk(f,id)?NULL:findChunk(f,id,index);
    OSStatus status=!writable(f)?kAudioFilePermissionsError:!chunk?kAudioFileInvalidChunkError:makeChunkFree(f,chunk);
    pthread_mutex_unlock(&f->lock);
    return status;
}

static OSStatus copyProperty(UInt32 *size,void *destination,const void *value,UInt32 required) {
    UInt32 available=*size;*size=required;
    if (available<required)return kAudioFileBadPropertySizeError;
    if (required && !destination)return -50;
    if (required)memcpy(destination,value,required);
    return 0;
}

static CFDictionaryRef copyInformation(AudioFileID f) {
    CFMutableDictionaryRef output=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,
                                                            &kCFTypeDictionaryValueCallBacks);
    if (!output)return NULL;
    Chunk *info=findChunk(f,'info',0);
    if (f->type!=kAudioFileCAFType || !info)return output;
    if (info->length<4 || info->length>INT32_MAX) {CFRelease(output);return NULL;}
    uint8_t *bytes=malloc((size_t)info->length);
    if (!bytes || !readExact(f,bytes,(size_t)info->length,info->offset)) {
        free(bytes);CFRelease(output);return NULL;
    }
    const uint8_t *p=bytes+4,*end=bytes+info->length;
    const uint32_t count=load32(bytes,0);
    for (uint32_t i=0;i<count;++i) {
        const uint8_t *keyEnd=memchr(p,0,(size_t)(end-p));
        const uint8_t *valueEnd=keyEnd?memchr(keyEnd+1,0,(size_t)(end-keyEnd-1)):NULL;
        if (!valueEnd) {CFRelease(output);output=NULL;break;}
        CFStringRef key=CFStringCreateWithBytes(NULL,p,keyEnd-p,kCFStringEncodingUTF8,0);
        CFStringRef value=CFStringCreateWithBytes(NULL,keyEnd+1,valueEnd-keyEnd-1,kCFStringEncodingUTF8,0);
        if (key && value)CFDictionarySetValue(output,key,value);
        CFRelease(key);CFRelease(value);
        p=valueEnd+1;
    }
    free(bytes);
    return output;
}

typedef struct { CFMutableDataRef data; uint32_t count; int invalid; } InfoWriter;
static void appendInfo(const void *key,const void *value,void *context) {
    InfoWriter *writer=context;
    if (writer->invalid)return;
    const void *fields[]={key,value};
    for (unsigned i=0;i<2;++i) {
        if (CFGetTypeID(fields[i])!=CFStringGetTypeID()) {writer->invalid=1;return;}
        CFStringRef string=fields[i];
        CFIndex length=CFStringGetMaximumSizeOfFileSystemRepresentation(string);
        if (length<1 || length>UINT32_MAX || (CFIndex)UINT32_MAX-CFDataGetLength(writer->data)<length) {
            writer->invalid=1;return;
        }
        char local[512],*utf8=length<=(CFIndex)sizeof(local)?local:malloc((size_t)length);
        if (!utf8 || !CFStringGetFileSystemRepresentation(string,utf8,length))writer->invalid=1;
        else CFDataAppendBytes(writer->data,(const UInt8 *)utf8,(CFIndex)strlen(utf8)+1);
        if (utf8!=local)free(utf8);
        if (writer->invalid)return;
    }
    ++writer->count;
}
static OSStatus storeInformation(AudioFileID f,CFDictionaryRef info) {
    if (!info || CFGetTypeID(info)!=CFDictionaryGetTypeID())return -50;
    InfoWriter writer={.data=CFDataCreateMutable(NULL,0)};
    if (!writer.data)return -108;
    const uint8_t zero[4]={0};CFDataAppendBytes(writer.data,zero,4);
    CFDictionaryApplyFunction(info,appendInfo,&writer);
    OSStatus status=-50;
    if (!writer.invalid) {
        store32(CFDataGetMutableBytePtr(writer.data),writer.count,0);
        status=storeChunk(f,'info',0,CFDataGetBytePtr(writer.data),(uint32_t)CFDataGetLength(writer.data));
    }
    CFRelease(writer.data);
    return status;
}

static int getPropertyFormat(AudioFileID f,AudioFilePropertyID id,UInt32 *size,UInt32 *canWrite) {
    uint32_t length=0,write=0;
    switch (id) {
    case kAudioFilePropertyDataFormat: length=sizeof(AudioStreamBasicDescription);break;
    case kAudioFilePropertyFormatList: length=sizeof(AudioFormatListItem);break;
    case kAudioFilePropertyFileFormat: case kAudioFilePropertyIsOptimized:
    case kAudioFilePropertyMaximumPacketSize: case kAudioFilePropertyPacketSizeUpperBound:
    case kAudioFilePropertyBitRate: case kAudioFilePropertyAudioTrackCount:length=sizeof(UInt32);break;
    case kAudioFilePropertyAudioDataByteCount: case kAudioFilePropertyAudioDataPacketCount:
    case kAudioFilePropertyDataOffset: case kAudioFilePropertyEstimatedDuration:length=sizeof(uint64_t);break;
    case kAudioFilePropertyDeferSizeUpdates: length=sizeof(UInt32);write=1;break;
    case kAudioFilePropertyPacketTableInfo:
        if (f->type!=kAudioFileCAFType || (!variablePackets(f) && !f->packetTableSet && !writable(f)))return 0;
        length=sizeof(AudioFilePacketTableInfo);write=1;break;
    case kAudioFilePropertyMagicCookieData: {
        if (f->type!=kAudioFileCAFType)return 0;
        const Chunk *chunk=findChunk(f,'kuki',0);
        if (chunk && chunk->length>UINT32_MAX)return 0;
        length=chunk?(UInt32)chunk->length:0;write=1;break;
    }
    case kAudioFilePropertyChannelLayout: {
        const Chunk *chunk=findChunk(f,'chan',0);
        if (f->type!=kAudioFileCAFType || (chunk && (chunk->length<12 || chunk->length>UINT32_MAX)))return 0;
        if (!chunk && f->format.mChannelsPerFrame>2)return 0;
        length=chunk?(UInt32)chunk->length:12;write=1;break;
    }
    case kAudioFilePropertyInfoDictionary: length=sizeof(CFDictionaryRef);write=f->type==kAudioFileCAFType;break;
    case kAudioFilePropertyChunkIDs: length=sizeof(CFArrayRef);break;
    default: return 0;
    }
    if (size)*size=length;
    if (canWrite)*canWrite=write&&writable(f);
    return 1;
}

OSStatus AudioFileGetPropertyInfo(AudioFileID f,AudioFilePropertyID id,UInt32 *size,UInt32 *canWrite) {
    if (!f)return kAudioFileNotOpenError;
    pthread_mutex_lock(&f->lock);
    int supported=getPropertyFormat(f,id,size,canWrite);
    pthread_mutex_unlock(&f->lock);
    return supported?0:kAudioFileUnsupportedPropertyError;
}
static OSStatus propertyLocked(AudioFileID f,AudioFilePropertyID id,UInt32 *size,void *out) {
    UInt32 required;
    if (!getPropertyFormat(f,id,&required,NULL))return kAudioFileUnsupportedPropertyError;
    if (*size<required) {*size=required;return kAudioFileBadPropertySizeError;}
    if (required && !out)return -50;
    *size=required;
    const uint64_t frames=f->packetTableSet?(uint64_t)f->packetTable.mNumberValidFrames:f->frames;
    switch (id) {
    case kAudioFilePropertyDataFormat:memcpy(out,&f->format,sizeof(f->format));return 0;
    case kAudioFilePropertyFileFormat:memcpy(out,&f->type,sizeof(f->type));return 0;
    case kAudioFilePropertyFormatList: {
        AudioFormatListItem item={.mASBD=f->format};
        item.mChannelLayoutTag=f->format.mChannelsPerFrame==1?kAudioChannelLayoutTag_Mono:
            f->format.mChannelsPerFrame==2?kAudioChannelLayoutTag_Stereo:
            kAudioChannelLayoutTag_Unknown|(f->format.mChannelsPerFrame&0xffff);
        memcpy(out,&item,sizeof(item));return 0;
    }
    case kAudioFilePropertyIsOptimized: case kAudioFilePropertyMaximumPacketSize:
    case kAudioFilePropertyPacketSizeUpperBound: case kAudioFilePropertyDeferSizeUpdates:
    case kAudioFilePropertyBitRate: case kAudioFilePropertyAudioTrackCount: {
        uint32_t value=f->maxPacket;
        if (id==kAudioFilePropertyIsOptimized)value=tailData(f);
        else if (id==kAudioFilePropertyDeferSizeUpdates)value=f->defer;
        else if (id==kAudioFilePropertyAudioTrackCount)value=1;
        else if (id==kAudioFilePropertyBitRate) {
            double rate=f->format.mBytesPerPacket && f->format.mFramesPerPacket?
                8.*f->format.mBytesPerPacket*f->format.mSampleRate/f->format.mFramesPerPacket:
                frames?8.*audioBytes(f)*f->format.mSampleRate/frames:0;
            value=(uint32_t)fmin(rate,UINT32_MAX);
        }
        memcpy(out,&value,sizeof(value));return 0;
    }
    case kAudioFilePropertyAudioDataByteCount: case kAudioFilePropertyAudioDataPacketCount: case kAudioFilePropertyDataOffset: {
        uint64_t value=id==kAudioFilePropertyAudioDataByteCount?audioBytes(f):
            id==kAudioFilePropertyAudioDataPacketCount?f->packetCount:f->chunks[f->dataIndex].offset;
        memcpy(out,&value,sizeof(value));return 0;
    }
    case kAudioFilePropertyEstimatedDuration: {
        double seconds=frames/f->format.mSampleRate;memcpy(out,&seconds,sizeof(seconds));return 0;
    }
    case kAudioFilePropertyPacketTableInfo: {
        AudioFilePacketTableInfo table=f->packetTableSet?f->packetTable:(AudioFilePacketTableInfo){(int64_t)frames,0,0};
        memcpy(out,&table,sizeof(table));return 0;
    }
    case kAudioFilePropertyMagicCookieData: {
        Chunk *chunk=findChunk(f,'kuki',0);
        return !chunk || readExact(f,out,required,chunk->offset)?0:ioError();
    }
    case kAudioFilePropertyChannelLayout: {
        Chunk *chunk=findChunk(f,'chan',0);
        if (chunk) {
            if (!readExact(f,out,required,chunk->offset))return ioError();
            uint8_t *word=out;
            uint32_t descriptions=load32(word+8,0);
            if (descriptions>(required-12)/20)return kAudioFileInvalidChunkError;
            for (size_t offset=0;offset<12+(size_t)descriptions*20;offset+=4)
                store32(word+offset,load32(word+offset,0),1);
        } else {
            uint32_t layout[3]={f->format.mChannelsPerFrame==1?kAudioChannelLayoutTag_Mono:kAudioChannelLayoutTag_Stereo,0,0};
            memcpy(out,layout,sizeof(layout));
        }
        return 0;
    }
    case kAudioFilePropertyInfoDictionary: {
        CFDictionaryRef info=copyInformation(f);
        if (!info)return kAudioFileInvalidChunkError;
        memcpy(out,&info,sizeof(info));return 0;
    }
    case kAudioFilePropertyChunkIDs: {
        CFMutableArrayRef ids=CFArrayCreateMutable(NULL,0,&kCFTypeArrayCallBacks);
        if (!ids)return -108;
        for (size_t i=0;i<f->chunkCount;++i) {
            uint32_t value=f->chunks[i].id;
            if (!value)continue;
            CFNumberRef number=CFNumberCreate(NULL,kCFNumberSInt32Type,&value);
            if (!number) {CFRelease(ids);return -108;}
            CFArrayAppendValue(ids,number);CFRelease(number);
        }
        memcpy(out,&ids,sizeof(ids));return 0;
    }
    default:return kAudioFileUnsupportedPropertyError;
    }
}
OSStatus AudioFileGetProperty(AudioFileID f,AudioFilePropertyID id,UInt32 *size,void *out) {
    if (!f)return kAudioFileNotOpenError;
    if (!size)return -50;
    pthread_mutex_lock(&f->lock);
    OSStatus status=propertyLocked(f,id,size,out);
    pthread_mutex_unlock(&f->lock);
    return status;
}

static OSStatus setPropertyLocked(AudioFileID f,AudioFilePropertyID id,UInt32 size,const void *value) {
    if (size && !value)return -50;
    if (!writable(f))return kAudioFilePermissionsError;
    switch (id) {
    case kAudioFilePropertyDeferSizeUpdates: {
        if (size!=sizeof(UInt32))return kAudioFileBadPropertySizeError;
        UInt32 flag;memcpy(&flag,value,sizeof(flag));
        if (!flag && f->dirty) {
            OSStatus status=syncHeaders(f);if(status)return status;
            if (variablePackets(f)) {status=savePacketTable(f);if(status)return status;}
        }
        f->defer=flag!=0;return 0;
    }
    case kAudioFilePropertyMagicCookieData:
        return f->type==kAudioFileCAFType?storeChunk(f,'kuki',0,value,size):kAudioFileUnsupportedPropertyError;
    case kAudioFilePropertyInfoDictionary: {
        if (size!=sizeof(CFDictionaryRef))return kAudioFileBadPropertySizeError;
        if (f->type!=kAudioFileCAFType)return kAudioFileUnsupportedPropertyError;
        CFDictionaryRef metadata;memcpy(&metadata,value,sizeof(metadata));return storeInformation(f,metadata);
    }
    case kAudioFilePropertyPacketTableInfo: {
        if (size!=sizeof(AudioFilePacketTableInfo))return kAudioFileBadPropertySizeError;
        if (f->type!=kAudioFileCAFType)return kAudioFileUnsupportedPropertyError;
        AudioFilePacketTableInfo next;memcpy(&next,value,sizeof(next));
        if (next.mNumberValidFrames<0 || next.mPrimingFrames<0 || next.mRemainderFrames<0)return -50;
        f->packetTable=next;f->packetTableSet=1;f->dirty=1;return 0;
    }
    case kAudioFilePropertyChannelLayout: {
        if (f->type!=kAudioFileCAFType)return kAudioFileUnsupportedPropertyError;
        if (size<12 || (size-12)%20)return kAudioFileBadPropertySizeError;
        if (load32((const uint8_t *)value+8,1)!=(size-12)/20)return kAudioFileBadPropertySizeError;
        uint8_t local[252],*encoded=size<=sizeof(local)?local:malloc(size);
        if (!encoded)return -108;
        for (UInt32 offset=0;offset<size;offset+=4)store32(encoded+offset,load32((const uint8_t *)value+offset,1),0);
        OSStatus status=storeChunk(f,'chan',0,encoded,size);
        if (encoded!=local)free(encoded);
        return status;
    }
    default:return kAudioFileUnsupportedPropertyError;
    }
}
OSStatus AudioFileSetProperty(AudioFileID f,AudioFilePropertyID id,UInt32 size,const void *value) {
    if (!f)return kAudioFileNotOpenError;
    pthread_mutex_lock(&f->lock);
    OSStatus status=setPropertyLocked(f,id,size,value);
    pthread_mutex_unlock(&f->lock);
    return status;
}

static const AudioFileTypeID fileTypes[]={kAudioFileCAFType,kAudioFileWAVEType,kAudioFileAIFFType,kAudioFileAIFCType};
OSStatus AudioFileGetGlobalInfoSize(AudioFilePropertyID id,UInt32 specSize,void *spec,UInt32 *size) {
    if (!size)return -50;
    if (id=='afrf' || id=='afwf') {*size=sizeof(fileTypes);return 0;}
    if (!spec || specSize!=sizeof(AudioFileTypeID))return kAudioFileBadPropertySizeError;
    if (id=='fmid') {*size=sizeof(AudioFormatID);return 0;}
    if (id=='ftnm') {*size=sizeof(CFStringRef);return 0;}
    *size=0;return kAudioFileUnsupportedPropertyError;
}
OSStatus AudioFileGetGlobalInfo(AudioFilePropertyID id,UInt32 specSize,void *spec,UInt32 *size,void *out) {
    UInt32 required;
    OSStatus status=AudioFileGetGlobalInfoSize(id,specSize,spec,&required);
    if (status)return status;
    if (!size)return -50;
    if (id=='afrf' || id=='afwf')return copyProperty(size,out,fileTypes,required);
    AudioFileTypeID type;memcpy(&type,spec,sizeof(type));
    const char *name;
    switch (type) {
    case kAudioFileCAFType:name="Core Audio Format";break;
    case kAudioFileWAVEType:name="WAVE";break;
    case kAudioFileAIFFType:name="AIFF";break;
    case kAudioFileAIFCType:name="AIFF-C";break;
    default:return kAudioFileUnsupportedFileTypeError;
    }
    if (id=='fmid') {
        AudioFormatID pcm=kAudioFormatLinearPCM;return copyProperty(size,out,&pcm,sizeof(pcm));
    }
    CFStringRef result=CFStringCreateWithCString(NULL,name,kCFStringEncodingUTF8);
    if (!result)return -108;
    status=copyProperty(size,out,&result,sizeof(result));
    if (status)CFRelease(result);
    return status;
}

struct MineExtAudioFile {
    AudioFileID file;
    AudioStreamBasicDescription client;
    uint64_t frame;
    AudioConverterRef converter;
    void *scratch;
    size_t capacity;
    int writing;
};
static OSStatus makeExtended(AudioFileID f,int writing,ExtAudioFileRef *out) {
    if (f->format.mFormatID!=kAudioFormatLinearPCM) {AudioFileClose(f);return kExtAudioFileError_InvalidDataFormat;}
    ExtAudioFileRef extended=calloc(1,sizeof(*extended));
    if (!extended) {AudioFileClose(f);return -108;}
    extended->file=f;extended->client=f->format;extended->writing=writing;
    *out=extended;return 0;
}
OSStatus ExtAudioFileOpenURL(CFURLRef url,ExtAudioFileRef *out) {
    if (!out)return -50;
    *out=NULL;
    AudioFileID file;
    OSStatus status=AudioFileOpenURL(url,kAudioFileReadPermission,0,&file);
    return status?status:makeExtended(file,0,out);
}
OSStatus ExtAudioFileCreateWithURL(CFURLRef url,AudioFileTypeID type,const AudioStreamBasicDescription *format,
                                   const AudioChannelLayout *layout,UInt32 flags,ExtAudioFileRef *out) {
    if (!out)return -50;
    *out=NULL;
    if (!format || format->mFormatID!=kAudioFormatLinearPCM)return kExtAudioFileError_InvalidDataFormat;
    AudioFileID file;
    OSStatus status=AudioFileCreateWithURL(url,type,format,flags,&file);
    if (status)return status;
    if (layout) {
        if (layout->mNumberChannelDescriptions>(UINT32_MAX-12)/20)status=kExtAudioFileError_InvalidPropertySize;
        else status=AudioFileSetProperty(file,kAudioFilePropertyChannelLayout,12+layout->mNumberChannelDescriptions*20,layout);
        if (status) {AudioFileClose(file);return status;}
    }
    return makeExtended(file,1,out);
}
OSStatus ExtAudioFileDispose(ExtAudioFileRef f) {
    if (!f)return -50;
    OSStatus status=AudioFileClose(f->file);
    if (f->converter)AudioConverterDispose(f->converter);
    free(f->scratch);free(f);return status;
}
OSStatus ExtAudioFileGetProperty(ExtAudioFileRef f,ExtAudioFilePropertyID id,UInt32 *size,void *out) {
    if (!f || !size)return -50;
    AudioFileID file=f->file;
    switch (id) {
    case kExtAudioFileProperty_FileDataFormat:return AudioFileGetProperty(file,kAudioFilePropertyDataFormat,size,out);
    case kExtAudioFileProperty_FileChannelLayout:return AudioFileGetProperty(file,kAudioFilePropertyChannelLayout,size,out);
    case kExtAudioFileProperty_FileMaxPacketSize:return AudioFileGetProperty(file,kAudioFilePropertyMaximumPacketSize,size,out);
    case kExtAudioFileProperty_PacketTable:return AudioFileGetProperty(file,kAudioFilePropertyPacketTableInfo,size,out);
    case kExtAudioFileProperty_ClientDataFormat:return copyProperty(size,out,&f->client,sizeof(f->client));
    case kExtAudioFileProperty_ClientMaxPacketSize:return copyProperty(size,out,&f->client.mBytesPerPacket,sizeof(UInt32));
    case kExtAudioFileProperty_AudioConverter:return copyProperty(size,out,&f->converter,sizeof(f->converter));
    case kExtAudioFileProperty_AudioFile:return copyProperty(size,out,&f->file,sizeof(f->file));
    case kExtAudioFileProperty_FileLengthFrames: {
        int64_t count=(int64_t)file->frames;return copyProperty(size,out,&count,sizeof(count));
    }
    default:return kExtAudioFileError_InvalidProperty;
    }
}
OSStatus ExtAudioFileSetProperty(ExtAudioFileRef f,ExtAudioFilePropertyID id,UInt32 size,const void *data) {
    if (!f || !data)return -50;
    if (id!=kExtAudioFileProperty_ClientDataFormat)return kExtAudioFileError_InvalidProperty;
    if (size!=sizeof(AudioStreamBasicDescription))return kExtAudioFileError_InvalidPropertySize;
    AudioStreamBasicDescription client;memcpy(&client,data,sizeof(client));
    if (client.mFormatID!=kAudioFormatLinearPCM)return kExtAudioFileError_NonPCMClientFormat;
    AudioFileID file=f->file;
    AudioStreamBasicDescription canonical=client;
    unsigned flags=client.mFormatFlags;
    unsigned pcmFlags=kAudioFormatFlagIsFloat|kAudioFormatFlagIsBigEndian|kAudioFormatFlagIsSignedInteger;
    if (!client.mChannelsPerFrame || flags&kAudioFormatFlagIsNonInterleaved ||
        !pcmFormat(&canonical,flags&pcmFlags) || client.mSampleRate!=file->format.mSampleRate ||
        client.mChannelsPerFrame!=file->format.mChannelsPerFrame)return kExtAudioFileError_InvalidDataFormat;
    AudioConverterRef converter=NULL;
    if (memcmp(&canonical,&file->format,sizeof(canonical))) {
        const AudioStreamBasicDescription *input=f->writing?&canonical:&file->format;
        const AudioStreamBasicDescription *output=f->writing?&file->format:&canonical;
        OSStatus status=AudioConverterNew(input,output,&converter);
        if (status)return status;
    }
    if (f->converter)AudioConverterDispose(f->converter);
    f->converter=converter;f->client=canonical;return 0;
}
static int resizeScratch(ExtAudioFileRef f,size_t size) {
    if (size<=f->capacity)return 1;
    void *buffer=realloc(f->scratch,size);
    if (!buffer)return 0;
    f->scratch=buffer;f->capacity=size;return 1;
}
OSStatus ExtAudioFileRead(ExtAudioFileRef f,UInt32 *count,AudioBufferList *buffers) {
    if (!f || !count || !buffers || buffers->mNumberBuffers!=1)return -50;
    if (f->writing)return kAudioFilePermissionsError;
    AudioBuffer *out=buffers->mBuffers;
    const UInt32 available=out->mDataByteSize/f->client.mBytesPerFrame;
    UInt32 frames=*count<available?*count:available;
    const UInt32 bpp=f->file->format.mBytesPerPacket;
    if (frames>UINT32_MAX/bpp)return kAudioFileDoesNotAllow64BitDataSizeError;
    UInt32 bytes=frames*bpp;
    void *destination=out->mData;
    if (f->converter) {
        if (!resizeScratch(f,bytes))return -108;
        destination=f->scratch;
    }
    OSStatus status=AudioFileReadPacketData(f->file,1,&bytes,NULL,(int64_t)f->frame,&frames,destination);
    if (status && status!=kAudioFileEndOfFileError)return status;
    if (f->converter && frames) {
        AudioBufferList input={1,{{f->client.mChannelsPerFrame,bytes,destination}}};
        status=AudioConverterConvertComplexBuffer(f->converter,frames,&input,buffers);
        if (status)return status;
    }
    f->frame+=frames;*count=frames;out->mDataByteSize=frames*f->client.mBytesPerFrame;
    return 0;
}
OSStatus ExtAudioFileWrite(ExtAudioFileRef f,UInt32 frames,const AudioBufferList *buffers) {
    if (!f || !buffers || buffers->mNumberBuffers!=1)return -50;
    if (!f->writing)return kAudioFilePermissionsError;
    const AudioBuffer *in=buffers->mBuffers;
    UInt32 bpp=f->file->format.mBytesPerPacket;
    if (frames>in->mDataByteSize/f->client.mBytesPerFrame || frames>UINT32_MAX/bpp)return -50;
    const void *source=in->mData;
    UInt32 bytes=frames*bpp;
    if (f->converter && frames) {
        if (!resizeScratch(f,bytes))return -108;
        AudioBufferList output={1,{{f->client.mChannelsPerFrame,bytes,f->scratch}}};
        OSStatus status=AudioConverterConvertComplexBuffer(f->converter,frames,buffers,&output);
        if (status)return status;
        source=f->scratch;
    }
    OSStatus status=AudioFileWritePackets(f->file,1,bytes,NULL,(int64_t)f->frame,&frames,source);
    f->frame+=frames;
    return status;
}
OSStatus ExtAudioFileSeek(ExtAudioFileRef f,int64_t frame) {
    if (!f || f->writing || frame<0 || (uint64_t)frame>f->file->frames)return kExtAudioFileError_InvalidSeek;
    f->frame=(uint64_t)frame;return 0;
}
OSStatus ExtAudioFileTell(ExtAudioFileRef file, int64_t *frame) {
    if (!file || !frame) return -50;
    *frame = (int64_t)file->frame;
    return 0;
}
