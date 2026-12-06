/* SPDX-License-Identifier: MIT -- public binary AIR compute and explicit GPU blit encoders. */
static MineMTLLibrary *newBinaryLibraryBytes(MineMTLDevice *device, const void *bytes,
                                              size_t size, NSURL *url, NSError **error) {
    mine_metal_handle handle=0;
    char diagnostic[4096]={0};
    int status=mine_host_metal_binary_library_create(device->_handle,bytes,size,&handle,diagnostic,sizeof(diagnostic));
    if (status) { libraryError(error,status,diagnostic); return nil; }
    MineMTLLibrary *library=[[MineMTLLibrary alloc] initWithHandle:handle device:device];
    if (!library) { libraryError(error,MINE_METAL_INTERNAL,"Cannot enumerate functions in the Metal library"); return nil; }
    uint32_t kind=0,count=0;
    char name[4096];
    status=mine_host_metal_binary_metadata(handle,UINT32_MAX,&kind,&count,name,sizeof(name));
    if (!status) {
        library->_type=kind;
        library->_sourceURL=[url copy];
        if (name[0]) {
            library->_installName=[[NSString alloc] initWithUTF8String:name];
            if (!library->_installName) status=MINE_METAL_INVALID;
        }
        if (count && !status) {
            NSMutableArray *dependencies=[NSMutableArray arrayWithCapacity:count];
            for (uint32_t i=0;i<count && !status;i++) {
                status=mine_host_metal_binary_metadata(handle,i,NULL,NULL,name,sizeof(name));
                if (status) break;
                NSString *dependency=[NSString stringWithUTF8String:name];
                if (!dependency.length) { status=MINE_METAL_INVALID; break; }
                [dependencies addObject:dependency];
            }
            library->_dependencies=[dependencies copy];
        }
    }
    if (status) {
        [library release];
        libraryError(error,status,"Invalid install name or dependency in the Metal library");
        return nil;
    }
    return library;
}
static id<MTLLibrary> mineNewBinaryLibrary(MineMTLDevice *device,dispatch_data_t data,NSError **error) {
    if (error) *error=nil;
    if (!data) { libraryError(error,MINE_METAL_INVALID,"Metal binary library requires dispatch_data_t"); return nil; }
    const void *bytes=NULL;
    size_t size=0;
    dispatch_data_t mapped=dispatch_data_create_map(data,&bytes,&size);
    if (!mapped) { libraryError(error,MINE_METAL_INVALID,"Cannot map the Metal binary library"); return nil; }
    @try { return newBinaryLibraryBytes(device,bytes,size,nil,error); }
    @finally { dispatch_release(mapped); }
}
@interface MineMTLComputePipelineState:NSObject<MTLComputePipelineState>{@public mine_metal_handle _handle;id<MTLDevice>_device;NSUInteger _maximum,_width;NSString*_label;
    NSData *_indirectBindings;
    BOOL _argumentParents[31],_indirectBuffers[31],_indirectTextures[128];
    BOOL _supportsIndirectCommands;
}
- (BOOL)loadIndirectBindings:(NSError **)error;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device info:(const mine_metal_compute_info*)info;
@end
@implementation MineMTLComputePipelineState
@synthesize device=_device,label=_label;
- (instancetype)initWithHandle:(mine_metal_handle)handle device:(id<MTLDevice>)device info:(const mine_metal_compute_info*)info{if((self=[super init])){_handle=handle;_device=[device retain];_maximum=info->max_threads;_width=info->execution_width;}return self;}
- (BOOL)loadIndirectBindings:(NSError **)error {
    size_t count=0;
    char message[512]={0};
    int status=mine_host_metal_compute_indirect_bindings(_handle,NULL,0,&count,message,sizeof(message));
    if (status) { libraryError(error,status,message); return NO; }
    if (!count) return YES;
    if (count>159) { libraryError(error,MINE_METAL_UNSUPPORTED,"Too many indirect compute bindings"); return NO; }
    NSMutableData *data=[NSMutableData dataWithLength:count*sizeof(mine_metal_indirect_binding)];
    mine_metal_indirect_binding *mappings=data.mutableBytes;
    status=mine_host_metal_compute_indirect_bindings(_handle,mappings,count,&count,message,sizeof(message));
    if (status) { libraryError(error,status,message); return NO; }
    for (size_t i=0;i<count;i++) {
        mine_metal_indirect_binding m=mappings[i];
        if (m.kind==MINE_AIR_ARGUMENT_SAMPLER) {
            libraryError(error,MINE_METAL_UNSUPPORTED,"Indirect compute sampler bindings are unsupported");
            return NO;
        }
        BOOL texture=m.kind==MINE_AIR_ARGUMENT_TEXTURE;
        if (m.buffer_index>=31 || (!texture && m.kind!=MINE_AIR_ARGUMENT_BUFFER && m.kind!=MINE_AIR_ARGUMENT_INLINE) ||
            m.binding>=(texture ? 128u : 31u) || (texture ? _indirectTextures[m.binding] : _indirectBuffers[m.binding])) {
            libraryError(error,MINE_METAL_INVALID,"Invalid indirect compute resource mapping"); return NO;
        }
        _argumentParents[m.buffer_index]=YES;
        if (texture) _indirectTextures[m.binding]=YES;
        else _indirectBuffers[m.binding]=YES;
    }
    _indirectBindings=[data copy];
    return YES;
}
- (NSUInteger)maxTotalThreadsPerThreadgroup{return _maximum;}
- (NSUInteger)threadExecutionWidth{return _width;}
- (BOOL)supportIndirectCommandBuffers{return _supportsIndirectCommands;}
- (void)dealloc{[_indirectBindings release];releaseHandle(_handle);[_device release];[_label release];[super dealloc];}
@end
@interface MTLComputePipelineReflection ()
- (instancetype)initWithArguments:(NSArray<MTLArgument *> *)arguments;
@end
@implementation MTLComputePipelineReflection
@synthesize arguments=_arguments;
- (instancetype)initWithArguments:(NSArray<MTLArgument *> *)arguments {
    if ((self=[super init])) _arguments=[arguments copy];
    return self;
}
- (NSArray<id<MTLBinding>> *)bindings { return _arguments; }
- (void)dealloc { [_arguments release]; [super dealloc]; }
@end
static id<MTLComputePipelineState> mineNewComputePipeline(MineMTLDevice *device, id<MTLFunction> function,
    NSArray<id<MTLDynamicLibrary>> *preloaded,NSArray *archives,MineMTLBinaryArchive *capture,MTLPipelineOption options,
    MTLAutoreleasedComputePipelineReflection *reflection, NSError **error) {
    if (error) *error=nil;
    if (reflection) *reflection=nil;
    const MTLPipelineOption reflectionOptions=options&(MTLPipelineOptionArgumentInfo|MTLPipelineOptionBufferTypeInfo);
    if (options&~(reflectionOptions|MTLPipelineOptionFailOnBinaryArchiveMiss)) {
        libraryError(error,MINE_METAL_UNSUPPORTED,"unsupported Metal compute pipeline option");
        return nil;
    }
    mine_metal_archive_request archive={0};
    if (!prepareArchiveRequest(device,archives,capture,options,&archive,error)) return nil;
    if (![(id)function isKindOfClass:MineMTLFunction.class] || function.device!=device ||
        function.functionType!=MTLFunctionTypeKernel) {
        libraryError(error,MINE_METAL_INVALID,"Compute pipeline requires this device's admitted kernel function");
        return nil;
    }
    MineMTLFunction *kernel=(MineMTLFunction *)function;
    mine_metal_handle linked=0,handle=0;
    if (!linkPipelineStage(kernel,preloaded,&linked,error)) return nil;
    mine_metal_compute_info info={.struct_size=sizeof(info)};
    char message[4096]={0};
    const mine_metal_handle functionHandle=linked ?: kernel->_handle;
    int status=archive.flags||archive.count ?
        mine_host_metal_compute_pipeline_archive(device->_handle,functionHandle,&handle,&info,message,sizeof(message),&archive) :
        mine_host_metal_compute_pipeline_create(device->_handle,functionHandle,&handle,&info,message,sizeof(message));
    releaseHandle(linked);
    if (status) { pipelineArchiveStatus(error,status,message); return nil; }
    MineMTLComputePipelineState *pipeline=[[MineMTLComputePipelineState alloc] initWithHandle:handle device:device info:&info];
    if (![pipeline loadIndirectBindings:error]) { [pipeline release]; return nil; }
    if (reflectionOptions && reflection) {
        NSArray *arguments=pipelineStageArguments(handle,MINE_MSL_COMPUTE,(options&MTLPipelineOptionBufferTypeInfo)!=0,error);
        if (!arguments) { [pipeline release]; return nil; }
        *reflection=[[[MTLComputePipelineReflection alloc] initWithArguments:arguments] autorelease];
    }
    return pipeline;
}
@implementation MineMTLDevice(MineAIRCompute)
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function error:(NSError **)error {
    return mineNewComputePipeline(self,function,nil,nil,nil,MTLPipelineOptionNone,NULL,error);
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithFunction:(id<MTLFunction>)function
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error {
    return mineNewComputePipeline(self,function,nil,nil,nil,options,reflection,error);
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor error:(NSError **)error {
    return [self newComputePipelineStateWithDescriptor:descriptor options:MTLPipelineOptionNone reflection:NULL error:error];
}
- (id<MTLComputePipelineState>)newComputePipelineStateWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
    options:(MTLPipelineOption)options reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error {
    return [self mineNewComputePipelineWithDescriptor:descriptor capture:nil options:options reflection:reflection error:error];
}
- (id<MTLComputePipelineState>)mineNewComputePipelineWithDescriptor:(MTLComputePipelineDescriptor *)descriptor
    capture:(MineMTLBinaryArchive *)capture options:(MTLPipelineOption)options
    reflection:(MTLAutoreleasedComputePipelineReflection *)reflection error:(NSError **)error {
    if (error) *error=nil;
    if (reflection) *reflection=nil;
    if (![descriptor isKindOfClass:MTLComputePipelineDescriptor.class]) return nil;
    if (descriptor.linkedFunctions.functions.count || descriptor.linkedFunctions.binaryFunctions.count ||
        descriptor.linkedFunctions.privateFunctions.count) return nil;
    MineMTLComputePipelineState *state=(id)mineNewComputePipeline(self,descriptor.computeFunction,
        descriptor.preloadedLibraries,descriptor.binaryArchives,capture,options,reflection,error);
    if (state) state->_supportsIndirectCommands=descriptor.supportIndirectCommandBuffers;
    return state;
}
@end
/* API misuse raises like Metal; an unsupported or backend failure is recorded
 * on the command buffer so the caller can observe -status/-error after commit
 * instead of being terminated by an exception it cannot catch. */
static void computeReject(MTLCommandBuffer*command,const char*text,int status){
 [command mineSetError:text status:status];
 if(status==MINE_METAL_INVALID)metalRaise([NSString stringWithUTF8String:text]);
}
static BOOL computeCommandReady(MTLCommandBuffer*command){
 if(command->_committed||command->_encoderActive||command->_error){metalRaise(@"Metal encoder requires an uncommitted command buffer without another active encoder");return NO;}
 mine_metal_handle handle=0;char text[2048];int status=mine_host_metal_compute_command(((MineMTLDevice*)command->_device)->_handle,command->_handle,&handle,text,sizeof(text));if(status){[command mineSetError:text status:status];return NO;}command->_handle=handle;command->_encoderActive=YES;return YES;
}

static BOOL mineComputeGeometryValid(MTLSize grid, MTLSize local) {
    return grid.width<=UINT32_MAX && grid.height<=UINT32_MAX && grid.depth<=UINT32_MAX &&
           local.width && local.height && local.depth &&
           local.width<=1024 && local.height<=1024 && local.depth<=1024;
}

@implementation MineMTLIndirectComputeCommand
- (instancetype)initWithDevice:(id<MTLDevice>)owner descriptor:(MTLIndirectCommandBufferDescriptor *)value {
    if ((self=[super init])) {
        device=[owner retain];
        descriptor=[value retain];
        if (!descriptor.inheritBuffers) buffers=[NSMutableDictionary new];
    }
    return self;
}
- (void)setComputePipelineState:(id<MTLComputePipelineState>)value {
    @synchronized(self) {
        if (encoded || descriptor.inheritPipelineState ||
            ![(id)value isKindOfClass:MineMTLComputePipelineState.class] || value.device!=device ||
            !value.supportIndirectCommandBuffers) {
            metalRaise(@"Invalid pipeline state for a Metal indirect compute command");
            return;
        }
        [value retain];
        [pipeline release];
        pipeline=value;
    }
}
- (void)setKernelBuffer:(MTLBuffer *)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index {
    @synchronized(self) {
        if (encoded || descriptor.inheritBuffers || index>=descriptor.maxKernelBufferBindCount ||
            !validRenderBuffer(buffer,offset,device)) {
            metalRaise(@"Invalid buffer binding for a Metal indirect compute command");
            return;
        }
        if (buffer) buffers[@(index)]=@[buffer,@(offset)];
        else [buffers removeObjectForKey:@(index)];
    }
}
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index {
    @synchronized(self) {
        NSUInteger limit=descriptor.maxKernelThreadgroupMemoryBindCount ?: 31;
        if (encoded || index>=limit || length>UINT32_MAX || length%16) {
            metalRaise(@"Invalid threadgroup memory binding for a Metal indirect compute command");
            return;
        }
        groupLengths[index]=(uint32_t)length;
    }
}
- (void)setBarrier {
    @synchronized(self) {
        if (encoded) { metalRaise(@"Set an indirect compute barrier before encoding the command"); return; }
        barrier=YES;
    }
}
- (void)clearBarrier {
    @synchronized(self) {
        if (encoded) { metalRaise(@"Clear an indirect compute barrier before encoding the command"); return; }
        barrier=NO;
    }
}
- (void)mineEncodeGrid:(MTLSize)extent local:(MTLSize)size groupMode:(BOOL)groups {
    MTLIndirectCommandType type=groups?MTLIndirectCommandTypeConcurrentDispatch:MTLIndirectCommandTypeConcurrentDispatchThreads;
    @synchronized(self) {
        if (encoded || !(descriptor.commandTypes&type) || !mineComputeGeometryValid(extent,size) ||
            (!descriptor.inheritPipelineState && !pipeline)) {
            metalRaise(@"Invalid indirect compute dispatch or command requires a reset");
            return;
        }
        grid=extent;
        local=size;
        groupMode=groups;
        encoded=YES;
    }
}
- (void)concurrentDispatchThreadgroups:(MTLSize)groups threadsPerThreadgroup:(MTLSize)size {
    [self mineEncodeGrid:groups local:size groupMode:YES];
}
- (void)concurrentDispatchThreads:(MTLSize)extent threadsPerThreadgroup:(MTLSize)size {
    [self mineEncodeGrid:extent local:size groupMode:NO];
}
- (void)reset {
    @synchronized(self) {
        [pipeline release];
        pipeline=nil;
        [buffers removeAllObjects];
        memset(groupLengths,0,sizeof(groupLengths));
        encoded=barrier=NO;
    }
}
- (void)dealloc {
    [pipeline release];
    [buffers release];
    [device release];
    [descriptor release];
    [super dealloc];
}
@end

typedef struct {
    MTLBuffer *arguments;
    NSUInteger offset;
    uint64_t selection;
    uint32_t slot;
} MineComputeDispatch;

@interface MineMTLComputeEncoder:NSObject<MTLComputeCommandEncoder>{MTLCommandBuffer*_command;MineMTLComputePipelineState*_pipeline;NSMutableDictionary*_buffers,*_textures;uint32_t _groupLengths[31],_inlineBindings;NSString*_label;BOOL _ended;}
- (instancetype)initWithCommand:(MTLCommandBuffer*)command;
- (void)encodeGrid:(MTLSize)grid local:(MTLSize)local groupMode:(BOOL)groups dispatch:(MineComputeDispatch)dispatch;
@end
static BOOL mineComputeTextureSupported(MTLTexture *texture,id<MTLDevice> device) {
 if(![texture isKindOfClass:MTLTexture.class]||texture.device!=device||texture.textureType!=MTLTextureType2D||
    texture.arrayLength!=1||texture.sampleCount!=1)return NO;
 switch(texture.pixelFormat) {
 case MTLPixelFormatR8Unorm: case MTLPixelFormatRG8Unorm:
 case MTLPixelFormatRGBA8Unorm: case MTLPixelFormatRGBA8Unorm_sRGB:
 case MTLPixelFormatBGRA8Unorm: case MTLPixelFormatBGRA8Unorm_sRGB:
 case MTLPixelFormatRGBA16Float: case MTLPixelFormatRGBA32Float:
  return YES;
 default:
  return NO;
 }
}
@implementation MineMTLComputeEncoder
@synthesize label=_label;
- (instancetype)initWithCommand:(MTLCommandBuffer*)command{if((self=[super init])){_command=[command retain];_buffers=[NSMutableDictionary new];_textures=[NSMutableDictionary new];}return self;}
- (id<MTLDevice>)device{return _command.device;}
- (void)setComputePipelineState:(id<MTLComputePipelineState>)state{
 if(_ended||![(id)state isKindOfClass:MineMTLComputePipelineState.class]||state.device!=self.device){computeReject(_command,"Invalid compute pipeline or ended encoder",MINE_METAL_INVALID);return;}[state retain];[_pipeline release];_pipeline=(id)state;
}
- (void)setBuffer:(MTLBuffer*)buffer offset:(NSUInteger)offset atIndex:(NSUInteger)index{
 if(_ended||index>=31||(buffer&&(![buffer isKindOfClass:MTLBuffer.class]||buffer.device!=self.device||offset>=buffer.length))||(!buffer&&offset)){computeReject(_command,"Invalid compute buffer/index/offset or ended encoder",MINE_METAL_INVALID);return;}
 _inlineBindings&=~(1u<<index);
 if(buffer)_buffers[@(index)]=@[buffer,@(offset)];else[_buffers removeObjectForKey:@(index)];
}
- (void)setThreadgroupMemoryLength:(NSUInteger)length atIndex:(NSUInteger)index {
    if (_ended || index>=31 || length>UINT32_MAX || length%16) {
        computeReject(_command,"Threadgroup memory needs a valid index and a multiple of 16 bytes",MINE_METAL_INVALID);
        return;
    }
    _groupLengths[index]=(uint32_t)length;
}
- (void)setBytes:(const void*)bytes length:(NSUInteger)length atIndex:(NSUInteger)index {
 if(_ended||index>=31||length>4096||(length&&!bytes)){
  computeReject(_command,"Invalid inline compute bytes, size or index",MINE_METAL_INVALID);return;
 }
 if(!length){[self setBuffer:nil offset:0 atIndex:index];return;}
 uint64_t token=0;char text[1024];
 int status=mine_host_metal_compute_set_bytes(_command->_handle,bytes,length,&token,text,sizeof(text));
 if(status){computeReject(_command,text,status);return;}
 _buffers[@(index)]=@[@(token),@((length+3)&~(NSUInteger)3)];
 _inlineBindings|=1u<<index;
}
- (void)setTexture:(MTLTexture*)texture atIndex:(NSUInteger)index{
 if(_ended||index>=128||(texture&&!mineComputeTextureSupported(texture,self.device))){computeReject(_command,"Compute texture requires a supported same-device single-layer 2D image",MINE_METAL_UNSUPPORTED);return;}
 char text[512];int status=[texture minePrepareSurfaceContents:text capacity:sizeof(text)];
 if(status){computeReject(_command,text,status);return;}
 if(texture)_textures[@(index)]=texture;else[_textures removeObjectForKey:@(index)];
}
- (void)encodeGrid:(MTLSize)grid local:(MTLSize)local groupMode:(BOOL)groups dispatch:(MineComputeDispatch)dispatch {
 if(_ended||!_pipeline||!mineComputeGeometryValid(grid,local)){computeReject(_command,"Invalid compute dispatch/local dimensions or pipeline state",MINE_METAL_INVALID);return;}
 mine_metal_compute_grid geometry={sizeof(geometry),groups,{grid.width,grid.height,grid.depth},
                                   {local.width,local.height,local.depth}};
 mine_metal_compute_indirect_grid indirect;
 mine_metal_compute_masked_grid masked;
 const mine_metal_compute_grid *plan=&geometry;
 if (dispatch.arguments) {
     geometry.struct_size=sizeof(indirect);
     indirect=(mine_metal_compute_indirect_grid){geometry,dispatch.arguments->_handle,dispatch.offset};
     plan=&indirect.grid;
 } else if (dispatch.selection) {
     geometry.struct_size=sizeof(masked);
     masked=(mine_metal_compute_masked_grid){geometry,dispatch.selection,dispatch.slot,0,0};
     plan=&masked.grid;
 }
 mine_metal_compute_binding bindings[MINE_METAL_MAX_COMPUTE_BINDINGS];
 NSUInteger count=0;
 for (uint32_t i=0;i<31;++i)
     if (_groupLengths[i])
         bindings[count++]=(mine_metal_compute_binding){i,MINE_METAL_THREADGROUP_BINDING,0,_groupLengths[i],0,0};
 for (NSNumber *index in _buffers) {
     if (_pipeline->_argumentParents[index.unsignedIntValue] || _pipeline->_indirectBuffers[index.unsignedIntValue]) continue;
     NSArray *value=_buffers[index];
     if (_inlineBindings&(1u<<index.unsignedIntValue)) {
         bindings[count++]=(mine_metal_compute_binding){index.unsignedIntValue,MINE_METAL_COMPUTE_INLINE_BINDING,
                                                        [value[0] unsignedLongLongValue],0,0,0};
     } else {
         MTLBuffer *buffer=value[0];
         bindings[count++]=(mine_metal_compute_binding){index.unsignedIntValue,1,buffer->_handle,[value[1] unsignedLongLongValue],0,0};
     }
 }
 for (NSNumber *index in _textures) {
     if (_pipeline->_indirectTextures[index.unsignedIntValue]) continue;
     MTLTexture *texture=_textures[index];
     uint32_t access=texture.usage&(MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite);
     bindings[count++]=(mine_metal_compute_binding){index.unsignedIntValue,2,texture->_handle,0,access,texture.textureType};
 }
 const mine_metal_indirect_binding *mappings=_pipeline->_indirectBindings.bytes;
 for (NSUInteger i=0;i<_pipeline->_indirectBindings.length/sizeof(*mappings);i++) {
     mine_metal_indirect_binding m=mappings[i];
     NSArray *argument=_buffers[@(m.buffer_index)];
     if (_inlineBindings&(1u<<m.buffer_index)) {
         if(m.kind!=MINE_AIR_ARGUMENT_INLINE || m.offset>=[argument[1] unsignedIntegerValue]) {
             computeReject(_command,"Required compute argument is outside the inline bytes or is a resource",
                           MINE_METAL_INVALID);return;
         }
         bindings[count++]=(mine_metal_compute_binding){m.binding,MINE_METAL_COMPUTE_INLINE_BINDING,
                                                        [argument[0] unsignedLongLongValue],m.offset,0,0};
         continue;
     }
     MTLBuffer *parent=[argument objectAtIndex:0];
     NSUInteger base=[[argument objectAtIndex:1] unsignedIntegerValue];
     if (!parent || base>=parent.length || m.offset>=parent.length-base) {
         computeReject(_command,"Indirect compute argument buffer or offset is invalid",MINE_METAL_INVALID);return;
     }
     NSUInteger position=base+m.offset;
     if (m.kind==MINE_AIR_ARGUMENT_INLINE) {
         bindings[count++]=(mine_metal_compute_binding){m.binding,1,parent->_handle,position,0,0};
         continue;
     }
     NSUInteger offset=0;
     id resource=[parent mineArgumentResourceAtOffset:position kind:m.kind bufferOffset:&offset];
     if (!resource) {computeReject(_command,"Required compute argument buffer resource is unbound",MINE_METAL_INVALID);return;}
     if (m.kind==MINE_AIR_ARGUMENT_BUFFER) {
         MTLBuffer *buffer=resource;
         bindings[count++]=(mine_metal_compute_binding){m.binding,1,buffer->_handle,offset,0,0};
     } else {
         MTLTexture *texture=resource;
         if (!mineComputeTextureSupported(texture,self.device)) {
             computeReject(_command,"Unsupported indirect compute texture",MINE_METAL_UNSUPPORTED);return;
         }
         char diagnostic[512]={0};
         int status=[texture minePrepareSurfaceContents:diagnostic capacity:sizeof(diagnostic)];
         if (status) {computeReject(_command,diagnostic,status);return;}
         uint32_t access=texture.usage&(MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite);
         bindings[count++]=(mine_metal_compute_binding){m.binding,2,texture->_handle,0,access,texture.textureType};
     }
 }
 char text[4096];int status=mine_host_metal_compute_dispatch(_command->_handle,_pipeline->_handle,plan,bindings,count,text,sizeof(text));if(status)computeReject(_command,text,status);
}
- (void)dispatchThreads:(MTLSize)grid threadsPerThreadgroup:(MTLSize)local {
    [self encodeGrid:grid local:local groupMode:NO dispatch:(MineComputeDispatch){0}];
}
- (void)dispatchThreadgroups:(MTLSize)groups threadsPerThreadgroup:(MTLSize)local {
    [self encodeGrid:groups local:local groupMode:YES dispatch:(MineComputeDispatch){0}];
}
- (void)dispatchThreadgroupsWithIndirectBuffer:(MTLBuffer *)indirect indirectBufferOffset:(NSUInteger)offset
    threadsPerThreadgroup:(MTLSize)local {
    if (![indirect isKindOfClass:MTLBuffer.class] || indirect.device!=self.device ||
        offset%4 || offset>indirect.length || sizeof(MTLDispatchThreadgroupsIndirectArguments)>indirect.length-offset) {
        computeReject(_command,"Invalid Metal indirect dispatch buffer or offset",MINE_METAL_INVALID);
        return;
    }
    [self encodeGrid:MTLSizeMake(1,1,1) local:local groupMode:YES
            dispatch:(MineComputeDispatch){.arguments=indirect,.offset=offset}];
}
- (void)mineExecuteCommands:(id<MTLIndirectCommandBuffer>)buffer withRange:(NSRange)range
    rangeBuffer:(MTLBuffer *)rangeBuffer offset:(NSUInteger)offset {
    MineMTLIndirectCommandBuffer *icb=(MineMTLIndirectCommandBuffer *)buffer;
    if (_ended || ![(id)buffer isKindOfClass:MineMTLIndirectCommandBuffer.class] || !icb->computeIndexes ||
        buffer.device!=self.device || range.location>buffer.size || range.length>buffer.size-range.location ||
        range.length>0x4000) {
        computeReject(_command,"Invalid compute indirect command buffer or execution range",MINE_METAL_INVALID);
        return;
    }
    if (rangeBuffer) range=NSMakeRange(0,buffer.size);
    if (icb->descriptor.inheritPipelineState && !_pipeline.supportIndirectCommandBuffers) {
        computeReject(_command,"The inherited pipeline must support indirect compute commands",MINE_METAL_INVALID);
        return;
    }
    NSMutableArray *entries=[NSMutableArray array];
    @synchronized(icb) {
        NSUInteger end=range.location+range.length;
        for (NSUInteger index=[icb->computeIndexes indexGreaterThanOrEqualToIndex:range.location];index<end;
             index=[icb->computeIndexes indexGreaterThanIndex:index])
            [entries addObject:icb->commands[@(index)]];
    }

    MineMTLComputePipelineState *savedPipeline=_pipeline;
    NSMutableDictionary *savedBuffers=_buffers, *savedTextures=_textures;
    uint32_t savedInline=_inlineBindings, savedGroupLengths[31];
    memcpy(savedGroupLengths,_groupLengths,sizeof(_groupLengths));
    uint64_t selection=0;
    @try {
        for (MineMTLIndirectComputeCommand *entry in entries) {
            @synchronized(entry) {
                if (!entry->encoded) continue;
                if (rangeBuffer && !selection) {
                    char diagnostic[512];
                    int status=mine_host_metal_compute_icb_range(_command->_handle,rangeBuffer->_handle,
                                        offset,(uint32_t)buffer.size,&selection,diagnostic,sizeof(diagnostic));
                    if (status) { computeReject(_command,diagnostic,status); break; }
                }
                if (!icb->descriptor.inheritPipelineState) _pipeline=(id)entry->pipeline;
                if (!icb->descriptor.inheritBuffers) {
                    _buffers=entry->buffers;
                    _textures=nil;
                    _inlineBindings=0;
                }
                memcpy(_groupLengths,entry->groupLengths,sizeof(_groupLengths));
                if (entry->barrier) {
                    char diagnostic[512];
                    int status=mine_host_metal_compute_barrier(_command->_handle,diagnostic,sizeof(diagnostic));
                    if (status) { computeReject(_command,diagnostic,status); break; }
                }
                [self encodeGrid:entry->grid local:entry->local groupMode:entry->groupMode
                        dispatch:(MineComputeDispatch){.selection=selection,.slot=entry->slot}];
                if (_command->_error) break;
            }
        }
    } @finally {
        _pipeline=savedPipeline;
        _buffers=savedBuffers;
        _textures=savedTextures;
        _inlineBindings=savedInline;
        memcpy(_groupLengths,savedGroupLengths,sizeof(_groupLengths));
    }
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)buffer withRange:(NSRange)range {
    [self mineExecuteCommands:buffer withRange:range rangeBuffer:nil offset:0];
}
- (void)executeCommandsInBuffer:(id<MTLIndirectCommandBuffer>)buffer indirectBuffer:(MTLBuffer *)range
    indirectBufferOffset:(NSUInteger)offset {
    if (![range isKindOfClass:MTLBuffer.class] || range.device!=self.device ||
        offset%4 || offset>range.length || sizeof(MTLIndirectCommandBufferExecutionRange)>range.length-offset) {
        computeReject(_command,"Invalid Metal indirect command range buffer or offset",MINE_METAL_INVALID);
        return;
    }
    [self mineExecuteCommands:buffer withRange:NSMakeRange(0,0) rangeBuffer:range offset:offset];
}
- (void)updateFence:(id<MTLFence>)fence { encodePassFence(_command,_ended,fence,MINE_METAL_FENCE_COMPUTE,YES); }
- (void)waitForFence:(id<MTLFence>)fence { encodePassFence(_command,_ended,fence,MINE_METAL_FENCE_COMPUTE,NO); }
- (void)endEncoding{if(_ended){metalRaise(@"Compute encoder already ended");return;}_ended=YES;_command->_encoderActive=NO;}
- (void)dealloc{[_pipeline release];[_buffers release];[_textures release];[_label release];[_command release];[super dealloc];}
@end
@interface MineMTLBlitEncoder:NSObject<MTLBlitCommandEncoder>{MTLCommandBuffer*_command;NSString*_label;BOOL _ended;}
- (instancetype)initWithCommand:(MTLCommandBuffer*)command;
- (void)copy:(MTLBuffer*)buffer texture:(MTLTexture*)texture toImage:(BOOL)direction offset:(NSUInteger)offset row:(NSUInteger)row image:(NSUInteger)imageBytes size:(MTLSize)size slice:(NSUInteger)slice level:(NSUInteger)level origin:(MTLOrigin)origin;
@end
static NSUInteger blitSliceCount(MTLTexture *texture) {
 return texture.textureType==MTLTextureTypeCube?6:texture.arrayLength;
}
static BOOL blitSubresource(MTLTexture *texture,id<MTLDevice> device,NSUInteger level,NSUInteger slice) {
 return [texture isKindOfClass:MTLTexture.class]&&texture.device==device&&
     (texture.textureType==MTLTextureType2D||texture.textureType==MTLTextureType2DArray||
      texture.textureType==MTLTextureTypeCube)&&texture.sampleCount==1&&
     level<texture.mipmapLevelCount&&slice<blitSliceCount(texture);
}
static MTLSize blitMipExtent(MTLTexture *texture,NSUInteger level) {
 NSUInteger width=texture.width>>level,height=texture.height>>level;
 return MTLSizeMake(width?width:1,height?height:1,1);
}
static NSUInteger blitMatchingLevel(MTLTexture *texture,NSUInteger width,NSUInteger height) {
 for(NSUInteger level=0;level<texture.mipmapLevelCount;++level) {
  MTLSize size=blitMipExtent(texture,level);
  if(size.width==width&&size.height==height)return level;
 }
 return NSNotFound;
}
static BOOL prepareTextureBlit(MTLCommandBuffer *command,MTLTexture *source,MTLTexture *destination) {
 char text[2048];
 int status=[source minePrepareSurfaceContents:text capacity:sizeof(text)];
 if(!status)status=[destination minePrepareSurfaceContents:text capacity:sizeof(text)];
 if(status)computeReject(command,text,status);
 return !status;
}
static BOOL encodeTextureBlit(MTLCommandBuffer *command,MTLTexture *source,MTLTexture *destination,
                              const mine_metal_texture_copy *copy) {
 char text[2048];
 int status=mine_host_metal_compute_copy_texture_region(command->_handle,source->_handle,destination->_handle,
                                                        copy,text,sizeof(text));
 if(status)computeReject(command,text,status);
 return !status;
}
@implementation MineMTLBlitEncoder
@synthesize label=_label;
- (instancetype)initWithCommand:(MTLCommandBuffer*)command{if((self=[super init]))_command=[command retain];return self;}
- (id<MTLDevice>)device{return _command.device;}
- (void)synchronizeResource:(id)resource {
 if(_ended||!([resource isKindOfClass:MTLBuffer.class]||[resource isKindOfClass:MTLTexture.class])||
    [resource device]!=self.device){
    computeReject(_command,"Metal synchronization requires an active blit encoder and a same-device resource",MINE_METAL_INVALID);return;
 }
 // Managed buffers use a coherent host-visible allocation. Every GPU write
 // records a host-read barrier. Managed textures stage only the region a
 // caller actually reads, and that transfer follows this command on the queue.
}
- (void)synchronizeTexture:(MTLTexture *)texture slice:(NSUInteger)slice level:(NSUInteger)level {
 if(!blitSubresource(texture,self.device,level,slice)){
    computeReject(_command,"Metal texture synchronization requires a valid 2D subresource",MINE_METAL_INVALID);return;
 }
 [self synchronizeResource:texture];
}
- (void)generateMipmapsForTexture:(MTLTexture *)texture {
 if(_ended||!blitSubresource(texture,self.device,0,0)) {
    computeReject(_command,"Mipmap generation requires an active blit encoder and a same-device 2D texture",MINE_METAL_INVALID);
    return;
 }
 if(texture.mipmapLevelCount==1)return;
 char text[512];
 int status=mine_host_metal_compute_mipmaps(_command->_handle,texture->_handle,text,sizeof(text));
 if(status)computeReject(_command,text,status);
}
- (void)copyFromBuffer:(MTLBuffer *)source sourceOffset:(NSUInteger)sourceOffset
    toBuffer:(MTLBuffer *)destination destinationOffset:(NSUInteger)destinationOffset size:(NSUInteger)size {
 if(_ended||![source isKindOfClass:MTLBuffer.class]||![destination isKindOfClass:MTLBuffer.class]||
    source.device!=self.device||destination.device!=self.device) {
  computeReject(_command,"Buffer blit requires an active encoder and same-device buffers",MINE_METAL_INVALID);
  return;
 }
 [source mineSyncExternalBytes];
 const mine_metal_buffer_copy region={sourceOffset,destinationOffset,size};
 char text[512]={0};
 int status=mine_host_metal_compute_copy_buffer(_command->_handle,source->_handle,destination->_handle,
     &region,text,sizeof(text));
 if(status)computeReject(_command,text,status);
 else [_command mineTrackExternalBufferWrite:destination offset:destinationOffset row:size rowBytes:size rows:1];
}
- (void)copy:(MTLBuffer*)buffer texture:(MTLTexture*)texture toImage:(BOOL)direction offset:(NSUInteger)offset row:(NSUInteger)row image:(NSUInteger)imageBytes size:(MTLSize)size slice:(NSUInteger)slice level:(NSUInteger)level origin:(MTLOrigin)origin{
 if(_ended||![buffer isKindOfClass:MTLBuffer.class]||buffer.device!=self.device||
    !blitSubresource(texture,self.device,level,slice)||origin.z||size.depth!=1||
    origin.x>UINT32_MAX||origin.y>UINT32_MAX||size.width>UINT32_MAX||size.height>UINT32_MAX) {
    BOOL validBuffer=[buffer isKindOfClass:MTLBuffer.class], validTexture=[texture isKindOfClass:MTLTexture.class];
    char detail[384];
    snprintf(detail,sizeof(detail),"Invalid buffer-texture blit: ended=%d buffer=%d sameBufferDevice=%d texture=%d sameTextureDevice=%d type=%lu samples=%lu slice=%lu/%lu mip=%lu/%lu origin=%lu,%lu,%lu size=%lu,%lu,%lu",
        (int)_ended,(int)validBuffer,(int)(validBuffer&&buffer.device==self.device),
        (int)validTexture,(int)(validTexture&&texture.device==self.device),validTexture?texture.textureType:0,
        validTexture?texture.sampleCount:0,slice,validTexture?texture.arrayLength:0,
        level,validTexture?texture.mipmapLevelCount:0,origin.x,origin.y,origin.z,size.width,size.height,size.depth);
    computeReject(_command,detail,MINE_METAL_INVALID);return;
 }
 char text[2048];int status=[texture minePrepareSurfaceContents:text capacity:sizeof(text)];
 if(status){computeReject(_command,text,status);return;}
 if (direction) [buffer mineSyncExternalBytes];
 mine_metal_image_copy copy={sizeof(copy),direction,origin.x,origin.y,size.width,size.height,offset,row,imageBytes,level,slice};
 status=mine_host_metal_compute_copy(_command->_handle,buffer->_handle,texture->_handle,&copy,text,sizeof(text));
 if(status)computeReject(_command,text,status);
 else if(!direction && [buffer mineHasExternalBytes]) {
    // Keep row padding in the caller's allocation intact.
    const NSUInteger rowBytes = [texture mineTransferPixelBytes] * size.width;
    [_command mineTrackExternalBufferWrite:buffer offset:offset row:row rowBytes:rowBytes rows:size.height];
 }
}
- (void)copyFromBuffer:(MTLBuffer*)buffer sourceOffset:(NSUInteger)offset sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)imageBytes sourceSize:(MTLSize)size toTexture:(MTLTexture*)texture destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)origin{[self copy:buffer texture:texture toImage:YES offset:offset row:row image:imageBytes size:size slice:slice level:level origin:origin];}
- (void)copyFromBuffer:(MTLBuffer*)buffer sourceOffset:(NSUInteger)offset sourceBytesPerRow:(NSUInteger)row sourceBytesPerImage:(NSUInteger)imageBytes sourceSize:(MTLSize)size toTexture:(MTLTexture*)texture destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)origin options:(NSUInteger)options {
 if(options){computeReject(_command,"Metal depth/stencil or PVRTC blit options are unsupported",MINE_METAL_UNSUPPORTED);return;}
 [self copy:buffer texture:texture toImage:YES offset:offset row:row image:imageBytes size:size slice:slice level:level origin:origin];
}
- (void)copyFromTexture:(MTLTexture*)texture sourceSlice:(NSUInteger)slice sourceLevel:(NSUInteger)level sourceOrigin:(MTLOrigin)origin sourceSize:(MTLSize)size toBuffer:(MTLBuffer*)buffer destinationOffset:(NSUInteger)offset destinationBytesPerRow:(NSUInteger)row destinationBytesPerImage:(NSUInteger)imageBytes{[self copy:buffer texture:texture toImage:NO offset:offset row:row image:imageBytes size:size slice:slice level:level origin:origin];}
- (void)copyFromTexture:(MTLTexture *)texture sourceSlice:(NSUInteger)slice sourceLevel:(NSUInteger)level
    sourceOrigin:(MTLOrigin)origin sourceSize:(MTLSize)size toBuffer:(MTLBuffer *)buffer
    destinationOffset:(NSUInteger)offset destinationBytesPerRow:(NSUInteger)row
    destinationBytesPerImage:(NSUInteger)imageBytes options:(NSUInteger)options {
    if (options) { computeReject(_command,"unsupported texture-to-buffer blit options",MINE_METAL_UNSUPPORTED); return; }
    [self copy:buffer texture:texture toImage:NO offset:offset row:row image:imageBytes size:size slice:slice level:level origin:origin];
}
- (void)copyFromTexture:(MTLTexture *)source sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel sourceOrigin:(MTLOrigin)sourceOrigin sourceSize:(MTLSize)size toTexture:(MTLTexture *)destination destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level destinationOrigin:(MTLOrigin)origin {
 if(_ended||!blitSubresource(source,self.device,sourceLevel,sourceSlice)||
    !blitSubresource(destination,self.device,level,slice)||sourceOrigin.z||origin.z||
    size.depth!=1||size.width>UINT32_MAX||size.height>UINT32_MAX||sourceOrigin.x>UINT32_MAX||sourceOrigin.y>UINT32_MAX||
    origin.x>UINT32_MAX||origin.y>UINT32_MAX) {
   computeReject(_command,"Texture blit requires compatible same-device 2D subresources",MINE_METAL_INVALID);return;
 }
 if(prepareTextureBlit(_command,source,destination)) {
   const mine_metal_texture_copy copy={size.width,size.height,
       {sourceOrigin.x,sourceOrigin.y,sourceLevel,sourceSlice},{origin.x,origin.y,level,slice}};
   encodeTextureBlit(_command,source,destination,&copy);
 }
}
- (void)copyFromTexture:(MTLTexture *)source toTexture:(MTLTexture *)destination {
 if(_ended||!blitSubresource(source,self.device,0,0)||!blitSubresource(destination,self.device,0,0)) {
   computeReject(_command,"Texture blit requires an active encoder and same-device 2D textures",MINE_METAL_INVALID);return;
 }
 NSUInteger sourceLevel=blitMatchingLevel(source,destination.width,destination.height),level=0;
 if(sourceLevel==NSNotFound) {
   sourceLevel=0;
   level=blitMatchingLevel(destination,source.width,source.height);
   if(level==NSNotFound) {
     computeReject(_command,"Texture blit found no matching mip level",MINE_METAL_INVALID);return;
   }
 }
 NSUInteger slices=MIN(blitSliceCount(source),blitSliceCount(destination));
 NSUInteger levels=MIN(source.mipmapLevelCount-sourceLevel,destination.mipmapLevelCount-level);
 [self copyFromTexture:source sourceSlice:0 sourceLevel:sourceLevel toTexture:destination
      destinationSlice:0 destinationLevel:level sliceCount:slices levelCount:levels];
}
- (void)copyFromTexture:(MTLTexture *)source sourceSlice:(NSUInteger)sourceSlice sourceLevel:(NSUInteger)sourceLevel
    toTexture:(MTLTexture *)destination destinationSlice:(NSUInteger)slice destinationLevel:(NSUInteger)level
    sliceCount:(NSUInteger)sliceCount levelCount:(NSUInteger)levelCount {
 if(_ended||!blitSubresource(source,self.device,sourceLevel,sourceSlice)||
    !blitSubresource(destination,self.device,level,slice)||source.pixelFormat!=destination.pixelFormat||
    !sliceCount||sliceCount>blitSliceCount(source)-sourceSlice||sliceCount>blitSliceCount(destination)-slice||
    !levelCount||levelCount>source.mipmapLevelCount-sourceLevel||levelCount>destination.mipmapLevelCount-level) {
   computeReject(_command,"Texture blit requires compatible textures and in-range slices and levels",MINE_METAL_INVALID);return;
 }
 MTLSize sourceSize=blitMipExtent(source,sourceLevel),destinationSize=blitMipExtent(destination,level);
 if(sourceSize.width!=destinationSize.width||sourceSize.height!=destinationSize.height) {
   computeReject(_command,"Texture blit mip levels have different dimensions",MINE_METAL_INVALID);return;
 }
 if(!prepareTextureBlit(_command,source,destination))return;
 for(NSUInteger mip=0;mip<levelCount;++mip) {
   MTLSize size=blitMipExtent(source,sourceLevel+mip);
   for(NSUInteger layer=0;layer<sliceCount;++layer) {
     const mine_metal_texture_copy copy={size.width,size.height,
         {0,0,sourceLevel+mip,sourceSlice+layer},{0,0,level+mip,slice+layer}};
     if(!encodeTextureBlit(_command,source,destination,&copy))return;
   }
 }
}
- (void)updateFence:(id<MTLFence>)fence { encodePassFence(_command,_ended,fence,MINE_METAL_FENCE_BLIT,YES); }
- (void)waitForFence:(id<MTLFence>)fence { encodePassFence(_command,_ended,fence,MINE_METAL_FENCE_BLIT,NO); }
- (void)endEncoding{if(_ended){metalRaise(@"Blit encoder already ended");return;}_ended=YES;_command->_encoderActive=NO;}
- (void)dealloc{[_command release];[_label release];[super dealloc];}
@end
@implementation MTLCommandBuffer(MineAIRCompute)
- (id<MTLComputeCommandEncoder>)computeCommandEncoder{if(!computeCommandReady(self))return nil;return [[[MineMTLComputeEncoder alloc]initWithCommand:self]autorelease];}
- (id<MTLBlitCommandEncoder>)blitCommandEncoder{if(!computeCommandReady(self))return nil;return [[[MineMTLBlitEncoder alloc]initWithCommand:self]autorelease];}
@end
