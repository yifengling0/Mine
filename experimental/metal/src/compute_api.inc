// SPDX-License-Identifier: MIT -- checked public bridge entry points, no second VkDevice.
extern "C" int mine_gfx_compute_device_limits(mine_gfx_device*h,mine_gfx_compute_limits*out,char*d,size_t cap){return guarded(d,cap,[&]{need(h&&out,"invalid compute limits output");auto device=h->object;std::lock_guard lock(device->mutex);*out=computeLimits(*device);});}
extern "C" int mine_gfx_compute_threadgroup_limits(mine_gfx_device *h, mine_gfx_threadgroup_limits *out) {
    if (out) *out = {};
    return guarded(nullptr, 0, [&] {
        need(h && out, "invalid threadgroup limits output");
        auto device = h->object;
        std::lock_guard lock(device->mutex);
        const auto &limits = computeLimits(*device);
        out->memory_bytes = device->properties.limits.maxComputeSharedMemorySize;
        std::copy_n(limits.local, 3, out->local);
    });
}
extern "C" int mine_gfx_compute_supports_formatless_image_writes(const mine_gfx_device *device) {
    return device && device->object->coreFeatures.shaderStorageImageWriteWithoutFormat;
}
extern "C" int mine_gfx_compute_pipeline_create(mine_gfx_device*h,const mine_air_module*module,mine_gfx_compute_pipeline**out,char*d,size_t cap){
 return mine_gfx_compute_pipeline_create_with_archive(h,module,nullptr,out,d,cap);
}
extern "C" int mine_gfx_compute_pipeline_create_with_archive(mine_gfx_device *h,const mine_air_module *module,
    const mine_gfx_archive_use *archive,mine_gfx_compute_pipeline **out,char *diag,size_t cap) {
 if(out)*out=nullptr;
 return guarded(diag,cap,[&]{
    need(h&&out,"invalid compute pipeline output/device");
    auto device=h->object;
    std::lock_guard lock(device->mutex);
    auto code=computeProgram(*device,module,archive);
    *out=new mine_gfx_compute_pipeline{device,std::move(code)};
 });
}
extern "C" int mine_gfx_compute_indirect_pipeline_create(mine_gfx_device *h,const mine_air_module *module,
    mine_gfx_compute_pipeline **out,char *diag,size_t cap) {
 if(out)*out=nullptr;
 return guarded(diag,cap,[&] {
    need(h&&out,"invalid indirect compute pipeline output/device");
    auto device=h->object;
    std::lock_guard lock(device->mutex);
    auto code=computeProgram(*device,module,nullptr,true);
    *out=new mine_gfx_compute_pipeline{device,std::move(code)};
 });
}
extern "C" int mine_gfx_compute_source_pipeline_create(mine_gfx_device *handle,const uint32_t *words,size_t bytes,
    const char *entry,const mine_air_resource *resources,size_t resourceCount,uint32_t requirements,
    const uint32_t local[3],mine_gfx_compute_pipeline **out,char *diag,size_t capacity) {
    return mine_gfx_compute_source_pipeline_create_with_archive(handle,words,bytes,entry,resources,resourceCount,
        requirements,local,nullptr,out,diag,capacity);
}
extern "C" int mine_gfx_compute_source_pipeline_create_with_archive(mine_gfx_device *handle,
    const uint32_t *words,size_t bytes,const char *entry,const mine_air_resource *resources,size_t resourceCount,
    uint32_t requirements,const uint32_t local[3],const mine_gfx_archive_use *archive,
    mine_gfx_compute_pipeline **out,char *diag,size_t capacity) {
    if (out) *out=nullptr;
    return guarded(diag,capacity,[&]{
        need(handle&&out,"invalid source compute pipeline output/device");
        auto device=handle->object;
        std::lock_guard lock(device->mutex);
        ComputeProgramInput input{words,bytes,entry,resources,resourceCount,requirements,local,nullptr,0,true};
        auto code=computeProgram(*device,input,archive);
        *out=new mine_gfx_compute_pipeline{device,std::move(code)};
    });
}
extern "C" void mine_gfx_compute_pipeline_destroy(mine_gfx_compute_pipeline*p){delete p;}
extern "C" uint64_t mine_gfx_buffer_size(const mine_gfx_buffer*b){return b?b->object->size:0;}
extern "C" int mine_gfx_compute_command_create(mine_gfx_device*h,mine_gfx_command**out,char*d,size_t cap){
 if(out)*out=nullptr;return guarded(d,cap,[&]{need(h&&out,"invalid compute command output/device");auto device=h->object;std::lock_guard lock(device->mutex);*out=new mine_gfx_command{makeComputeLeaf(device)};device->stats.command_creates++;});
}
extern "C" int mine_gfx_compute_encoder_begin(mine_gfx_command *handle,int *reuse,char *diag,size_t cap) {
    if (reuse) *reuse=0;
    return guarded(diag,cap,[&] {
        need(handle&&reuse,"invalid compute encoder boundary");
        ComputeRecording recording(*handle);
        const auto &pass=recording.pass;
        if (pass->hasPassFence()) return;
        pass->compute->encoderBegin=pass->compute->operations.size();
        *reuse=1;
    });
}
static int recordComputeDispatch(mine_gfx_command *h,mine_gfx_compute_pipeline *const *variants,size_t count,
 const mine_gfx_compute_buffer *buffers,size_t bufferCount,const mine_gfx_compute_image *images,size_t imageCount,
 const uint32_t grid[3],const uint32_t local[3],bool exact,const mine_gfx_buffer *arguments,
 uint64_t argumentOffset,char *diag,size_t cap,uint64_t selection=0,uint32_t slot=0) {
 return guarded(diag,cap,[&]{
  need(h&&variants&&count&&count<=8&&grid&&local&&(!bufferCount||buffers)&&(!imageCount||images)&&
       bufferCount<=31&&imageCount<=128,"invalid compute dispatch variants or bindings");
  const auto d=commandDevice(*h);
  auto *p=variants[0];
  need(p&&p->owner==d,"compute dispatch requires a same-device pipeline");
  need(arguments ? (p->code->indirectOnly||p->code->source) : !p->code->indirectOnly,
       "compute pipeline does not support the selected dispatch geometry");
  // Pipeline creation already initialized the immutable capabilities.
  const auto alignment=d->properties.limits.minStorageBufferOffsetAlignment;
  const auto &limits=d->computeCapabilities;
  mine_compute::Grid plan;
  try{plan=mine_compute::grid(grid,local,false,limits.local,limits.max_threads,limits.groups);}
  catch(const std::invalid_argument &error){throw Error(MINE_GFX_UNSUPPORTED,error.what());}
  auto regions=mine_compute::dispatchRegions(plan,exact);
  need(count==regions.count,"incorrect number of compute region variants");
  std::map<uint32_t,const mine_gfx_compute_buffer*>boundBuffers;std::map<uint32_t,const mine_gfx_compute_image*>boundImages;
  for(size_t i=0;i<bufferCount;i++){auto&b=buffers[i];need(!b.reserved&&b.binding<31&&b.buffer&&boundBuffers.emplace(b.binding,&b).second,"invalid/duplicate compute buffer binding");need(b.buffer->object->owner==d,"compute buffer belongs to a different device");}
  for(size_t i=0;i<imageCount;i++){auto&b=images[i];need(b.access&&!(b.access&~3u)&&b.binding<128&&b.image&&boundImages.emplace(b.binding,&b).second,"invalid/duplicate compute image binding");need(b.image->object->owner==d,"compute image belongs to a different device");}
  ComputeOperation op;
  if(arguments) {
   static_assert(sizeof(VkDispatchIndirectCommand)==3*sizeof(uint32_t));
   op.indirectBuffer=arguments->object;
   op.indirectOffset=argumentOffset;
   need(op.indirectBuffer->owner==d&&(op.indirectBuffer->flags&VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT)&&
        argumentOffset%4==0&&argumentOffset<=op.indirectBuffer->size&&
        sizeof(VkDispatchIndirectCommand)<=op.indirectBuffer->size-argumentOffset,
        "indirect compute dispatch buffer usage, alignment or range invalid");
  }
  ComputeSubranges subranges;
  for(auto&r:p->code->resources){ComputeResource resource;resource.info=r;
   if(r.kind==MINE_AIR_RESOURCE_BUFFER){auto it=boundBuffers.find(r.binding);need(it!=boundBuffers.end(),"required AIR buffer binding missing");auto&b=*it->second;resource.buffer=b.buffer->object;resource.offset=b.offset;resource.size=b.size;
    need((resource.buffer->usage&MINE_GFX_STORAGE_BUFFER)&&b.size>=r.stride&&b.offset<=resource.buffer->size&&b.size<=resource.buffer->size-b.offset,"AIR buffer usage or subrange invalid");
    const auto leading=b.offset%alignment;
    if(leading) {
        if(leading>UINT32_MAX||p->code->subrangeWords.empty())throw Error(MINE_GFX_UNSUPPORTED,"unaligned descriptor base requires an AIR storage-buffer layout");
        subranges.emplace_back(r.binding,uint32_t(leading));
        resource.offset-=leading;
        resource.size+=leading;
    }
    need(resource.size<=d->properties.limits.maxStorageBufferRange,"AIR buffer subrange exceeds Vulkan descriptor limit");
   }else{auto it=boundImages.find(r.binding);need(it!=boundImages.end(),"required AIR texture binding missing");need((it->second->access&r.access)==r.access,"texture usage does not admit AIR access");resource.image=it->second->image->object;
    if(r.kind==MINE_AIR_RESOURCE_SAMPLED_IMAGE_2D){
     need(r.access==MINE_AIR_READ,"AIR sampled texture is not read-only");
     requireComputeSampled(*resource.image,p->code->sampledFeatures);
    }else{
     if(resource.image->videoFrame.opaque||resource.image->importedVideo)
      throw Error(MINE_GFX_UNSUPPORTED,"decoded video planes require read-only float/half sampling");
     requireComputeStorage(*resource.image,r.image_format);
    }
   }
   op.resources.push_back(std::move(resource));
  }
  for(size_t index=0;index<count;++index){
   const auto &box=regions.items[index];
   auto *variant=variants[index];
   need(variant && variant->owner==d && variant->code->local==box.local,
        "compute region requires a same-device pipeline of matching size");
   const auto &code=*variant->code;
   need(!code.indirectOnly||arguments,"direct compute region requires a bounds-aware pipeline");
   if(exact) need(code.regions,"compute pipeline does not accept dispatch regions");
   if(!exact && code.fullWorkgroups && grid[0] && grid[1] && grid[2])
    for(unsigned axis=0;axis<3;++axis) if(grid[axis]%local[axis])
     throw Error(MINE_GFX_UNSUPPORTED,"partial barrier dispatch requires exact workgroup variants");
   if(index){
    const auto &base=*op.code;
    need(code.entry==base.entry && code.sampledFeatures==base.sampledFeatures && code.setCount==base.setCount &&
         code.samplers.size()==base.samplers.size() && code.resources.size()==base.resources.size() &&
         (code.resources.empty() || !std::memcmp(code.resources.data(),base.resources.data(),
                                                  code.resources.size()*sizeof(mine_air_resource))),
         "compute region variants have incompatible resource layouts");
   }
   ComputeRegion &region=index?op.tails.emplace_back():static_cast<ComputeRegion &>(op);
   region.code=variant->code;
   if(!subranges.empty()) region.subrange=computeSubrangePipeline(*d,*region.code,subranges);
   region.groups=box.groups;
   region.push.extent=plan.extent;
   // Source kernels only expose the invocation ID and use a uniform bounds
   // guard. Indirect dispatch always provides complete, in-range groups.
   if(arguments&&code.source) region.push.extent.fill(UINT32_MAX);
   region.push.threadOrigin=box.threadOrigin;
   region.push.groupOrigin=box.groupOrigin;
   region.push.groupCount=plan.groups;
   region.push.requestedLocal=plan.local;
  }
  // Validation and cold variant compilation precede the short publication
  // lock. A submit racing this call can close the command before attachment.
  ComputeRecording recording(*h);
  const auto &command=recording.pass;
  if(selection) {
   const auto &ranges=command->compute->ranges;
   need(selection<=ranges.size()&&slot<ranges[selection-1]->capacity,
        "compute indirect selection is outside the active command range");
   op.range=ranges[selection-1];
   op.rangeSlot=slot;
  }
  auto image=computeWriteOutput(op);
  command->compute->operations.emplace_back(std::move(op));
  if(image)std::atomic_store(&command->computeOutput,std::move(image));
 });
}
extern "C" int mine_gfx_compute_dispatch(mine_gfx_command *h,mine_gfx_compute_pipeline *p,
 const mine_gfx_compute_buffer *buffers,size_t bufferCount,const mine_gfx_compute_image *images,size_t imageCount,
 const uint32_t grid[3],char *diag,size_t cap){
 return recordComputeDispatch(h,&p,1,buffers,bufferCount,images,imageCount,grid,p?p->code->local.data():nullptr,false,nullptr,0,diag,cap);
}
extern "C" int mine_gfx_compute_dispatch_indirect(mine_gfx_command *h,mine_gfx_compute_pipeline *p,
 const mine_gfx_compute_buffer *buffers,size_t bufferCount,const mine_gfx_compute_image *images,size_t imageCount,
 const mine_gfx_buffer *arguments,uint64_t argumentOffset,char *diag,size_t cap) {
 if(!arguments) return guarded(diag,cap,[]{need(false,"missing indirect compute argument buffer");});
 const auto *local=p?p->code->local.data():nullptr;
 return recordComputeDispatch(h,&p,1,buffers,bufferCount,images,imageCount,local,local,false,arguments,argumentOffset,diag,cap);
}
extern "C" int mine_gfx_compute_dispatch_regions(mine_gfx_command *h,mine_gfx_compute_pipeline *const *variants,size_t count,
 const mine_gfx_compute_buffer *buffers,size_t bufferCount,const mine_gfx_compute_image *images,size_t imageCount,
 const uint32_t grid[3],const uint32_t local[3],char *diag,size_t cap){
 return recordComputeDispatch(h,variants,count,buffers,bufferCount,images,imageCount,grid,local,true,nullptr,0,diag,cap);
}
extern "C" int mine_gfx_compute_dispatch_masked(mine_gfx_command *h,mine_gfx_compute_pipeline *const *variants,size_t count,
 const mine_gfx_compute_buffer *buffers,size_t bufferCount,const mine_gfx_compute_image *images,size_t imageCount,
 const uint32_t grid[3],const uint32_t local[3],int exact,uint64_t selection,uint32_t slot,char *diag,size_t cap) {
 if(!selection) return guarded(diag,cap,[]{need(false,"missing compute indirect selection");});
 return recordComputeDispatch(h,variants,count,buffers,bufferCount,images,imageCount,grid,local,exact!=0,
                              nullptr,0,diag,cap,selection,slot);
}
extern "C" int mine_gfx_compute_icb_range(mine_gfx_command *handle,const mine_gfx_buffer *arguments,
 uint64_t offset,uint32_t capacity,uint64_t *selection,char *diag,size_t cap) {
 if(selection)*selection=0;
 return guarded(diag,cap,[&] {
  need(handle&&arguments&&capacity&&selection,"invalid compute indirect command execution range");
  ComputeRecording recording(*handle);
  const auto &source=arguments->object;
  need(source->owner==recording.pass->owner&&(source->flags&VK_BUFFER_USAGE_STORAGE_BUFFER_BIT)&&
       offset%4==0&&offset<=source->size&&8<=source->size-offset,
       "compute indirect range buffer usage, alignment or size invalid");
  auto range=std::make_shared<ComputeRangeMask>();
  range->source=source;
  range->offset=offset;
  range->capacity=capacity;
  ComputeOperation operation;
  operation.kind=ComputeOperation::RangeMask;
  operation.range=range;
  auto &batch=*recording.pass->compute;
  batch.ranges.push_back(std::move(range));
  try { batch.operations.emplace_back(std::move(operation)); }
  catch (...) { batch.ranges.pop_back(); throw; }
  *selection=batch.ranges.size();
 });
}
extern "C" int mine_gfx_compute_barrier(mine_gfx_command *handle,char *diag,size_t cap) {
 return guarded(diag,cap,[&] {
  need(handle,"invalid compute barrier command");
  ComputeRecording recording(*handle);
  ComputeOperation operation;
  operation.kind=ComputeOperation::Barrier;
  recording.pass->compute->operations.emplace_back(std::move(operation));
 });
}
extern "C" int mine_gfx_compute_copy_buffer(mine_gfx_command *h,mine_gfx_buffer *source,mine_gfx_buffer *destination,
    uint64_t sourceOffset,uint64_t destinationOffset,uint64_t size,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  need(h&&source&&destination,"invalid buffer blit input");
  ComputeRecording recording(*h);
  const auto &command=recording.pass;
  const auto &device=command->owner;
  auto src=source->object,dst=destination->object;
  need(src->owner==device&&dst->owner==device&&
       (src->flags&VK_BUFFER_USAGE_TRANSFER_SRC_BIT)&&(dst->flags&VK_BUFFER_USAGE_TRANSFER_DST_BIT),
       "buffer blit requires same-device transfer-capable resources");
  need(((sourceOffset|destinationOffset|size)&3)==0,"buffer blit offsets and size must be 4-byte aligned");
  need(sourceOffset<=src->size&&size<=src->size-sourceOffset&&
       destinationOffset<=dst->size&&size<=dst->size-destinationOffset,"buffer blit range out of bounds");
  if(!size)return;
  need(src->buffer!=dst->buffer||sourceOffset+size<=destinationOffset||
       destinationOffset+size<=sourceOffset,"buffer blit ranges overlap");
  need(!overlappingHeapRanges(src->heap.get(),sourceOffset,size,dst->heap.get(),destinationOffset,size),
       "buffer blit aliases overlapping heap memory");
  ComputeOperation operation;
  operation.kind=ComputeOperation::BufferToBuffer;
  operation.sourceBuffer=std::move(src);
  operation.buffer=std::move(dst);
  operation.bufferCopy={sourceOffset,destinationOffset,size};
  command->compute->operations.push_back(std::move(operation));
 });
}
extern "C" int mine_gfx_compute_copy_image(mine_gfx_command*h,mine_gfx_buffer*b,mine_gfx_target*t,uint32_t toImage,uint32_t x,uint32_t y,uint32_t width,uint32_t height,uint64_t offset,uint64_t row,uint64_t imageStride,char*diag,size_t cap){
 return mine_gfx_compute_copy_image_region(h,b,t,toImage,{x,y,0,0},width,height,offset,row,imageStride,diag,cap);
}
static void requireBlitSubresource(const Target &image,mine_gfx_subresource region) {
 need(region.level<image.mipLevels&&region.slice<image.arrayLength&&
      image.samples==VK_SAMPLE_COUNT_1_BIT,"blit subresource out of range");
}
extern "C" int mine_gfx_compute_copy_image_region(mine_gfx_command *h,mine_gfx_buffer *b,mine_gfx_target *t,
    uint32_t toImage,mine_gfx_subresource region,uint32_t width,uint32_t height,
    uint64_t offset,uint64_t row,uint64_t imageStride,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  need(h&&b&&t&&toImage<=1,"invalid buffer/image blit input");
  ComputeRecording recording(*h);
  const auto &command=recording.pass;
  const auto &d=command->owner;
  auto image=t->object;
  need(b->object->owner==d&&image->owner==d&&(b->object->usage&MINE_GFX_STORAGE_BUFFER),
       "blit requires same-device transfer-capable resources");
  requireBlitSubresource(*image,region);
  uint64_t bytes = 0;
  try {
   bytes=mine_compute::transfer(image->mipWidth(region.level),image->mipHeight(region.level),region.x,region.y,
       width,height,offset,row,imageStride,b->object->size,blitPixelBytes(*image,toImage));
  } catch(const std::invalid_argument &error) {
   throw Error(MINE_GFX_INVALID,error.what());
  }
  if(image->heap&&b->object->heap)
   need(!overlappingHeapRanges(b->object->heap.get(),offset,bytes,image->heap.get(),0,image->heap->size),
        "buffer and texture blit aliases overlapping heap memory");
  const auto kind=toImage?ComputeOperation::BufferToImage:ComputeOperation::ImageToBuffer;
  auto &operations=command->compute->operations;
  if(operations.size()>command->compute->encoderBegin) {
   auto &last=operations.back();
   // Consecutive full rows of the same transfer need only one Vulkan copy and barrier.
   if(last.kind==kind && last.buffer==b->object && last.image==image &&
      last.destination.level==region.level && last.destination.slice==region.slice &&
      last.destination.x==region.x && last.width==width && last.row==row &&
      region.y>=last.destination.y && region.y-last.destination.y==last.height &&
      row && offset>=last.offset && (offset-last.offset)/row==last.height && (offset-last.offset)%row==0) {
    last.height+=height;
    last.bufferSize=offset-last.offset+bytes;
    return;
   }
  }
  ComputeOperation op;
  op.kind=kind;
  op.buffer=b->object;
  op.image=std::move(image);
  op.destination=region;
  op.width=width;
  op.height=height;
  op.offset=offset;
  op.row=row;
  op.bufferSize=bytes;
  command->compute->operations.push_back(std::move(op));
 });
}
extern "C" int mine_gfx_compute_copy_texture(mine_gfx_command *h,mine_gfx_target *source,mine_gfx_target *destination,
    uint32_t sourceX,uint32_t sourceY,uint32_t x,uint32_t y,uint32_t width,uint32_t height,char *diag,size_t cap) {
 return mine_gfx_compute_copy_texture_region(h,source,destination,{sourceX,sourceY,0,0},{x,y,0,0},width,height,diag,cap);
}
extern "C" int mine_gfx_compute_copy_texture_region(mine_gfx_command *h,mine_gfx_target *source,mine_gfx_target *destination,
    mine_gfx_subresource src,mine_gfx_subresource dst,uint32_t width,uint32_t height,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  need(h&&source&&destination&&width&&height,"invalid texture blit input");
  ComputeRecording recording(*h);
  const auto &command=recording.pass;
  const auto &d=command->owner;
  auto s=source->object,t=destination->object;
  need(s->owner==d&&t->owner==d&&s->format==t->format,"texture blit requires same-device textures of the same format");
  if(s!=t&&s->heap&&t->heap)
   need(!overlappingHeapRanges(s->heap.get(),0,s->heap->size,t->heap.get(),0,t->heap->size),
        "texture blit aliases overlapping heap memory");
  need(s!=t||src.slice!=dst.slice||src.level!=dst.level,"texture blit needs distinct subresources");
  blitPixelBytes(*s,false);blitPixelBytes(*t,true);
  const auto fits=[&](const Target &image,mine_gfx_subresource region) {
   requireBlitSubresource(image,region);
   const auto w=image.mipWidth(region.level),h=image.mipHeight(region.level);
   return region.x<=w&&width<=w-region.x&&region.y<=h&&height<=h-region.y;
  };
  need(fits(*s,src)&&fits(*t,dst),"texture blit region out of bounds");
  ComputeOperation op;
  op.kind=ComputeOperation::ImageToImage;
  op.source=std::move(s);op.sourceRegion=src;
  op.image=std::move(t);op.destination=dst;
  op.width=width;op.height=height;
  command->compute->operations.push_back(std::move(op));
 });
}
extern "C" int mine_gfx_compute_mipmaps(mine_gfx_command *h,mine_gfx_target *target,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  need(h&&target,"invalid mipmap input");
  auto texture=target->object;
  ComputeRecording recording(*h);
  const auto &command=recording.pass;
  const auto &d=command->owner;
  need(texture->owner==d,"mipmaps require a same-device texture");
  if(texture->mipLevels==1)return;
  need(texture->blittable&&texture->mipView&&!texture->external,"mipmaps require an owned, single-sample color texture");
  constexpr auto required=VK_FORMAT_FEATURE_BLIT_SRC_BIT|VK_FORMAT_FEATURE_BLIT_DST_BIT|
      VK_FORMAT_FEATURE_SAMPLED_IMAGE_FILTER_LINEAR_BIT;
  if((optimalFormatFeatures(*d,sampledColorFormat(texture->format))&required)!=required)
   throw Error(MINE_GFX_UNSUPPORTED,"GPU cannot generate mipmaps for this Metal pixel format");
  ComputeOperation op;
  op.kind=ComputeOperation::GenerateMipmaps;
  op.image=std::move(texture);
  command->compute->operations.push_back(std::move(op));
 });
}
