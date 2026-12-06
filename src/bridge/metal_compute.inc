// SPDX-License-Identifier: MIT -- real binary library and same-device public compute bridge.
using GroupLengths=std::array<uint32_t,31>;
using ComputeVariantKey=std::tuple<std::array<uint32_t,3>,GroupLengths,bool>;
struct ComputePipeline final:Object {
 uint32_t dynamicMask=0;
 bool exactWorkgroups=false;
 std::shared_ptr<Device>device;std::shared_ptr<Function>function;
 mine_gfx_compute_limits limits{};
 std::mutex mutex;
 std::shared_ptr<mine_air_kernel_reflection> reflection;
 std::map<ComputeVariantKey,std::shared_ptr<mine_gfx_compute_pipeline>> programs;
 ComputePipeline(std::shared_ptr<Device>d,std::shared_ptr<Function>f):Object(Kind::ComputePipeline),device(std::move(d)),function(std::move(f)){}
};
int airStatus(int status){return status==MINE_AIR_UNSUPPORTED?MINE_METAL_UNSUPPORTED:status==MINE_AIR_NOT_FOUND?MINE_METAL_NOT_FOUND:status==MINE_AIR_INTERNAL?MINE_METAL_INTERNAL:MINE_METAL_COMPILE;}
constexpr std::array<uint32_t,3> defaultComputeLocal{1,1,1};
constexpr size_t maxCachedComputeVariants = 32;

std::shared_ptr<mine_air_module> computeModule(const Function &function,
    const std::array<uint32_t,3> &local,bool *entryCacheHit=nullptr,bool indirect=false) {
    if (!indirect && local==defaultComputeLocal && function.air)
        return function.air;
    auto &entry=*function.entry;
    // An indirect dispatch is already made of complete groups. AIR should use
    // Vulkan's real invocation geometry, which is unknown when the CPU encodes.
    const uint32_t flags=indirect
        ? function.computeFlags&~(MINE_AIR_DISPATCH_GUARD|MINE_AIR_DISPATCH_REGIONS) : function.computeFlags;
    const auto key=std::pair(flags,local);
    std::lock_guard lock(entry.computeMutex);
    if (auto found=entry.computeModules.find(key); found!=entry.computeModules.end()) {
        if (entryCacheHit) *entryCacheHit=true;
        return found->second;
    }
    mine_air_options options{sizeof(options), flags, {local[0], local[1], local[2]}};
    char text[4096]{};
    mine_air_module *raw = nullptr;
    int status;
    if (function.specialization) {
        // Hash the final LLVM module, after specialization and linking. The
        // original metallib HASH is identical for different constants/providers.
        auto input=renderInput(function);
        if (!entry.linkedKernelIdentity) {
            std::array<uint8_t,mine::sha256Size> digest;
            if (mine::sha256(static_cast<const unsigned char *>(input.bytes),input.byte_count,digest.data()))
                entry.linkedKernelIdentity=digest;
        }
        status=MINE_AIR_NOT_FOUND;
        if (entry.linkedKernelIdentity)
            status=mine_air_cache_lookup(entry.linkedKernelIdentity->data(),entry.name.c_str(),&options,&raw);
        if (!status && entryCacheHit) *entryCacheHit=true;
        if (status==MINE_AIR_NOT_FOUND) {
            if (!entry.linkedKernelLibrary) {
                mine_air_library *library=nullptr;
                status=mine_air_parse_library(input.bytes,input.byte_count,MINE_AIR_LLVM_BITCODE,&library,text,sizeof(text));
                if (status) throw Failure{airStatus(status),text};
                entry.linkedKernelLibrary={library,mine_air_library_destroy};
            }
            status=mine_air_compile_kernel(entry.linkedKernelLibrary.get(),entry.name.c_str(),&options,&raw,text,sizeof(text));
            // Dynamic threadgroup lengths are applied later in computeVariant.
            if (!status && entry.linkedKernelIdentity)
                mine_air_cache_store(entry.linkedKernelIdentity->data(),raw);
        } else if (status) {
            throw Failure{airStatus(status),"failed to look up the specialized AIR kernel"};
        }
    } else {
        status=mine_metallib_compile_kernel(function.library->container,entry.name.c_str(),&options,&raw,text,sizeof(text));
    }
    if (status) throw Failure{airStatus(status), text};
    std::shared_ptr<mine_air_module> module(raw,mine_air_module_destroy);
    if (entry.computeModules.size()<maxCachedComputeVariants || local==defaultComputeLocal)
        entry.computeModules.emplace(key,module);
    return module;
}

std::shared_ptr<Function> binaryFunction(std::shared_ptr<Library> library, std::shared_ptr<Entry> entry) {
    require(entry->type == 3, MINE_METAL_UNSUPPORTED, "AIR vertex/fragment translation is not yet supported");
    auto function = std::make_shared<Function>(library, entry, nullptr);
    if (mine_gfx_compute_supports_formatless_image_writes(library->device->graphics))
        function->computeFlags|=MINE_AIR_BIND_TEXTURE_FORMATS;
    // A library with install-name dependencies can only be compiled after the
    // pipeline descriptor has supplied overrides and resolved its dependencies.
    if (!mine_metallib_dependency_count(library->container))
        function->air=computeModule(*function,defaultComputeLocal,&function->airCacheHit);
    return function;
}
int binaryLibraryCreate(uint64_t device, const void *bytes, size_t size, uint64_t *out, char *diag, size_t cap) {
    if (out) *out = 0;
    return guarded(diag, cap, [&] {
        require(out && bytes && size, MINE_METAL_INVALID, "empty binary Metal library");
        auto library = cachedLibrary(lookup<Device>(device, Kind::Device), 'B', bytes, size, [&](Library &object) {
            char text[4096]{};
            auto status = mine_metallib_parse_library(bytes, size, &object.container, text, sizeof(text));
            if (status) throw Failure{airStatus(status), text};
            const bool dynamic = mine_metallib_is_dynamic(object.container);
            const size_t count = mine_metallib_entry_count(object.container);
            require(dynamic || count, MINE_METAL_COMPILE, "binary Metal library has no functions");
            for (size_t i = 0; i < count; ++i) {
                mine_metallib_entry info{};
                status = mine_metallib_get_entry(object.container, i, &info);
                require(!status && info.name && *info.name, MINE_METAL_COMPILE, "invalid metallib entry metadata");
                // External definitions participate in dynamic linkage and have no standalone pipeline stage.
                if (dynamic && info.function_type == MINE_METALLIB_EXTERN) continue;
                require(info.function_type <= MINE_METALLIB_KERNEL || info.function_type == MINE_METALLIB_VISIBLE,
                        MINE_METAL_UNSUPPORTED, "unknown metallib function type");
                auto entry = std::make_shared<Entry>();
                entry->name = info.name;
                entry->type = info.function_type + 1;
                entry->binaryIndex = i;
                object.entries.push_back(std::move(entry));
            }
        });
        *out = save(library);
    });
}
std::shared_ptr<mine_gfx_compute_pipeline> computeVariant(ComputePipeline &pipeline,
    const std::array<uint32_t,3> &local,const GroupLengths &lengths,char *diag,size_t capacity,
    const mine_gfx_archive_use *archive=nullptr,bool indirect=false) {
    ComputeVariantKey key{local,lengths,indirect&&!pipeline.function->module};
    std::lock_guard lock(pipeline.mutex);
    if (auto found = pipeline.programs.find(key); found != pipeline.programs.end())
        return found->second;

    mine_gfx_compute_pipeline *raw = nullptr;
    int status;
    const auto &function = *pipeline.function;
    if (function.module) {
        size_t wordCount = 0, resourceCount = 0;
        const auto *words = mine_msl_module_words(function.module, &wordCount);
        const auto *resources = mine_msl_module_compute_resources(function.module, &resourceCount);
        status = mine_gfx_compute_source_pipeline_create_with_archive(pipeline.device->graphics, words,
            wordCount * sizeof(*words), function.entry->name.c_str(), resources, resourceCount,
            mine_msl_module_compute_requirements(function.module), local.data(), archive, &raw, diag, capacity);
    } else {
        auto module = computeModule(function,local,nullptr,indirect);
        if (pipeline.dynamicMask) {
            mine_air_module *sized=nullptr;
            status=mine_air_module_size_threadgroup(module.get(),lengths.data(),&sized,diag,capacity);
            if (status) throw Failure{status==MINE_AIR_INVALID?MINE_METAL_INVALID:airStatus(status),
                                     diag&&capacity&&*diag?diag:"invalid threadgroup memory"};
            module={sized,mine_air_module_destroy};
        }
        status = indirect
            ? mine_gfx_compute_indirect_pipeline_create(pipeline.device->graphics,module.get(),&raw,diag,capacity)
            : mine_gfx_compute_pipeline_create_with_archive(pipeline.device->graphics,module.get(),
                                                            archive,&raw,diag,capacity);
    }
    if (status) throw Failure{gfxStatus(status), diag && *diag ? diag : "compute pipeline creation failed"};
    std::shared_ptr<mine_gfx_compute_pipeline> program(raw, mine_gfx_compute_pipeline_destroy);
    if (pipeline.programs.size() < maxCachedComputeVariants)
        pipeline.programs.emplace(key, program);
    return program;
}
int computePipelineArchive(uint64_t deviceHandle,uint64_t functionHandle,uint64_t *out,
    mine_metal_compute_info *info,char *diag,size_t capacity,const mine_metal_archive_request *request) {
    if (out) *out=0;
    return guarded(diag,capacity,[&]{
        require(out&&info&&info->struct_size==sizeof(*info),MINE_METAL_INVALID,
                "invalid compute pipeline output ABI");
        auto device=lookup<Device>(deviceHandle,Kind::Device);
        ArchiveUse archive(request,device);
        auto function=lookup<Function>(functionHandle,Kind::Function);
        require(function->library->device==device&&function->entry->type==3&&(function->library->container||function->module),
                MINE_METAL_INVALID,"compute function must be compiled for this device");
        auto pipeline=std::make_shared<ComputePipeline>(device,function);
        int status=mine_gfx_compute_device_limits(device->graphics,&pipeline->limits,diag,capacity);
        if (status)
            throw Failure{gfxStatus(status),diag&&capacity&&*diag?diag:"compute limits unavailable"};
        if (!function->module) {
            auto module=computeModule(*function,defaultComputeLocal);
            pipeline->dynamicMask=mine_air_module_dynamic_threadgroup_mask(module.get());
            pipeline->exactWorkgroups=(mine_air_module_flags(module.get())&MINE_AIR_DISPATCH_REGIONS) &&
                                      (mine_air_module_requirements(module.get())&MINE_AIR_REQUIRE_FULL_WORKGROUPS);
        }
        if (pipeline->dynamicMask && archive.options.capture)
            throw Failure{MINE_METAL_UNSUPPORTED,"archive requires fixed compute threadgroup memory"};
        if (pipeline->dynamicMask && archive.options.strict)
            throw Failure{MINE_METAL_ARCHIVE_MISS,"compute pipeline requires dispatch-time threadgroup compilation"};
        if (!pipeline->dynamicMask)
            computeVariant(*pipeline,defaultComputeLocal,{},diag,capacity,request ? &archive.options : nullptr);
        *info={sizeof(*info),pipeline->limits.max_threads,pipeline->limits.execution_width,0};
        *out=save(pipeline);
    });
}
int computePipelineCreate(uint64_t device,uint64_t function,uint64_t *out,
                          mine_metal_compute_info *info,char *diag,size_t cap) {
    return computePipelineArchive(device,function,out,info,diag,cap,nullptr);
}
int computeIndirectBindings(uint64_t handle,mine_metal_indirect_binding *out,size_t capacity,
        size_t *count,char *diag,size_t diagnosticCapacity) {
    if (count) *count=0;
    return guarded(diag,diagnosticCapacity,[&] {
        require(count && (out || !capacity),MINE_METAL_INVALID,"invalid indirect compute binding query");
        auto pipeline=lookup<ComputePipeline>(handle,Kind::ComputePipeline);
        if (pipeline->function->module) return;
        auto module=computeModule(*pipeline->function,defaultComputeLocal);
        auto bindings=mine_air_module_indirect_bindings(module.get(),count);
        if (out) {
            require(capacity>=*count,MINE_METAL_INVALID,"indirect compute binding output is too small");
            if (*count) std::copy_n(bindings,*count,out);
        }
    });
}
int computePipelineReflection(uint64_t handle,size_t index,size_t *count,mine_shader_argument *out,
    mine_shader_member *members,size_t memberCapacity,char *diag,size_t capacity) {
    if (count) *count=0;
    return guarded(diag,capacity,[&]{
        require(count,MINE_METAL_INVALID,"missing Metal compute reflection count");
        const auto pipeline=lookup<ComputePipeline>(handle,Kind::ComputePipeline);
        const auto *module=pipeline->function->module;
        if (!module) {
            std::lock_guard lock(pipeline->mutex);
            if (!pipeline->reflection) {
                auto input=renderInput(*pipeline->function);
                mine_air_kernel_reflection *raw=nullptr;
                char message[512]{};
                int status=mine_air_kernel_reflection_create(&input,&raw,message,sizeof(message));
                if (status) throw Failure{airStatus(status),message};
                pipeline->reflection={raw,mine_air_kernel_reflection_destroy};
            }
            int status=mine_air_kernel_reflection_get(pipeline->reflection.get(),index,count,out,members,memberCapacity);
            require(!status,MINE_METAL_INVALID,"invalid Metal binary reflection argument index or member capacity");
            return;
        }
        size_t argumentCount=0;
        const auto *arguments=mine_msl_module_arguments(module,&argumentCount);
        if (!out) {
            *count=argumentCount;
            return;
        }
        require(index<argumentCount,MINE_METAL_INVALID,"invalid Metal compute reflection argument index");
        *out=arguments[index];
        if (members) {
            size_t n=0;
            const auto *fields=mine_msl_module_argument_members(module,index,&n);
            require(n<=memberCapacity,MINE_METAL_INVALID,"Metal compute reflection member capacity too small");
            if (n) std::copy_n(fields,n,members);
        }
        *count=out->member_count;
    });
}
int computeCommand(uint64_t dh,uint64_t previous,uint64_t*out,char*diag,size_t cap){
    if (out) *out=0;
    return guarded(diag,cap,[&] {
        require(out,MINE_METAL_INVALID,"null compute command output");
        auto device=lookup<Device>(dh,Kind::Device);
        auto root=previous?lookup<Command>(previous,Kind::Command):nullptr;
        if (root) {
            require(root->device==device,MINE_METAL_INVALID,"compute command device mismatch");
            if (root->mode==4) {
                int reuse=0;
                const int status=mine_gfx_compute_encoder_begin(root->value,&reuse,diag,cap);
                if (status) throw Failure{gfxStatus(status),diag&&*diag?diag:"compute encoder boundary failed"};
                if (reuse) {
                    *out=previous;
                    return;
                }
            }
        }
        mine_gfx_command *raw=nullptr;
        const int status=mine_gfx_compute_command_create(device->graphics,&raw,diag,cap);
        if (status) throw Failure{gfxStatus(status),diag&&*diag?diag:"compute command creation failed"};
        std::unique_ptr<mine_gfx_command,decltype(&mine_gfx_command_destroy)> leaf(raw,mine_gfx_command_destroy);
        if (root) {
            appendCommand(*root,raw,4,diag,cap);
            *out=previous;
        } else {
            root=std::make_shared<Command>(device,raw);
            leaf.release();
            root->mode=4;
            *out=save(std::move(root));
        }
    });
}
int computeSetBytes(uint64_t handle,const void *bytes,size_t size,uint64_t *out,char *diag,size_t cap) {
 if (out) *out=0;
 return guarded(diag,cap,[&] {
  require(out&&bytes&&size&&size<=4096,MINE_METAL_INVALID,"invalid inline compute bytes");
  auto command=lookup<Command>(handle,Kind::Command);
  require(command->mode==4,MINE_METAL_INVALID,"inline compute bytes require a compute encoder");
  const auto slice=uploadInline(*command,bytes,size,MINE_GFX_STORAGE_BUFFER,diag,cap);
  std::lock_guard lock(command->inlineComputeMutex);
  command->inlineCompute.push_back(slice);
  *out=command->inlineCompute.size();
 });
}
int computeDispatch(uint64_t ch,uint64_t ph,const mine_metal_compute_grid*grid,const mine_metal_compute_binding*bindings,size_t count,char*diag,size_t cap){
 return guarded(diag,cap,[&]{
  require(grid&&(grid->struct_size==sizeof(*grid)||grid->struct_size==sizeof(mine_metal_compute_indirect_grid)||
                 grid->struct_size==sizeof(mine_metal_compute_masked_grid))&&
          grid->group_mode<=1&&(!count||bindings)&&count<=MINE_METAL_MAX_COMPUTE_BINDINGS,
          MINE_METAL_INVALID,"invalid compute dispatch ABI");
  auto command=lookup<Command>(ch,Kind::Command);
  auto pipeline=lookup<ComputePipeline>(ph,Kind::ComputePipeline);
  require(command->mode==4&&command->device==pipeline->device,MINE_METAL_INVALID,"compute command/pipeline device mismatch");
  const auto *indirect=grid->struct_size==sizeof(mine_metal_compute_indirect_grid)
      ? reinterpret_cast<const mine_metal_compute_indirect_grid *>(grid) : nullptr;
  const auto *masked=grid->struct_size==sizeof(mine_metal_compute_masked_grid)
      ? reinterpret_cast<const mine_metal_compute_masked_grid *>(grid) : nullptr;
  require(!masked||(masked->selection&&!masked->reserved&&!masked->reserved2),
          MINE_METAL_INVALID,"invalid compute indirect selection ABI");
  std::shared_ptr<Buffer> arguments;
  if(indirect) {
   require(grid->group_mode==1&&grid->grid[0]==1&&grid->grid[1]==1&&grid->grid[2]==1,
           MINE_METAL_INVALID,"invalid indirect compute dispatch geometry");
   arguments=lookup<Buffer>(indirect->argument_buffer,Kind::Buffer);
   require(arguments->device==command->device,MINE_METAL_INVALID,"indirect compute buffer device mismatch");
  }
  mine_compute::Grid plan;
  try{plan=mine_compute::grid(grid->grid,grid->local,grid->group_mode,pipeline->limits.local,pipeline->limits.max_threads,pipeline->limits.groups);}catch(const std::invalid_argument&e){throw Failure{MINE_METAL_UNSUPPORTED,e.what()};}
  GroupLengths lengths{};uint32_t groupIndices=0;
  std::vector<mine_gfx_compute_buffer>buffers;std::vector<mine_gfx_compute_image>images;std::vector<std::shared_ptr<Object>>pins;
  for(size_t i=0;i<count;i++){auto&b=bindings[i];if (b.kind==MINE_METAL_THREADGROUP_BINDING) {
       require(b.index<31 && !(groupIndices&(1u<<b.index)) && !b.handle && !b.access && !b.image_type &&
               b.offset<=UINT32_MAX && !(b.offset%16),MINE_METAL_INVALID,"invalid dynamic threadgroup binding");
       groupIndices|=1u<<b.index;
       if (pipeline->dynamicMask&(1u<<b.index)) lengths[b.index]=uint32_t(b.offset);
   } else if(b.kind==MINE_METAL_COMPUTE_INLINE_BINDING) {
       std::lock_guard lock(command->inlineComputeMutex);
       require(b.handle&&b.handle<=command->inlineCompute.size()&&!b.access&&!b.image_type,
               MINE_METAL_INVALID,"invalid inline compute binding");
       const auto &slice=command->inlineCompute[b.handle-1];
       require(b.offset<slice.size,MINE_METAL_INVALID,"inline compute offset outside its slice");
       buffers.push_back({b.index,0,slice.buffer,slice.offset+b.offset,slice.size-b.offset});
   } else if(b.kind==1){require(!b.access&&!b.image_type,MINE_METAL_INVALID,"invalid compute buffer metadata");auto object=lookup<Buffer>(b.handle,Kind::Buffer);require(object->device==command->device,MINE_METAL_INVALID,"compute buffer device mismatch");uint64_t size=mine_gfx_buffer_size(object->value);require(b.offset<size,MINE_METAL_INVALID,"compute buffer offset out of range");buffers.push_back({b.index,0,object->value,b.offset,size-b.offset});pins.push_back(object);}
   else{require(b.kind==2&&!b.offset&&b.image_type==2&&b.access&&!(b.access&~3u),MINE_METAL_UNSUPPORTED,"AIR texture requires 2D shader-read/write metadata");auto object=lookup<Texture>(b.handle,Kind::Texture);require(object->device==command->device,MINE_METAL_INVALID,"compute texture device mismatch");images.push_back({b.index,b.access,object->value});pins.push_back(object);}}
  int status;
  auto regions=mine_compute::dispatchRegions(plan,pipeline->exactWorkgroups);
  if(indirect) {
   auto program=computeVariant(*pipeline,plan.local,lengths,diag,cap,nullptr,true);
   status=mine_gfx_compute_dispatch_indirect(command->value,program.get(),buffers.data(),buffers.size(),
       images.data(),images.size(),arguments->value,indirect->argument_offset,diag,cap);
  }else if(!masked && regions.count==1 && regions.items[0].local==plan.local){
   auto program=computeVariant(*pipeline,plan.local,lengths,diag,cap);
   status=mine_gfx_compute_dispatch(command->value,program.get(),buffers.data(),buffers.size(),
       images.data(),images.size(),plan.extent.data(),diag,cap);
  }else{
   std::array<std::shared_ptr<mine_gfx_compute_pipeline>,8> retained;
   std::array<mine_gfx_compute_pipeline *,8> programs{};
   for(unsigned i=0;i<regions.count;++i){
    retained[i]=computeVariant(*pipeline,regions.items[i].local,lengths,diag,cap);
    programs[i]=retained[i].get();
   }
   if(masked)
    status=mine_gfx_compute_dispatch_masked(command->value,programs.data(),regions.count,buffers.data(),buffers.size(),
       images.data(),images.size(),plan.extent.data(),plan.local.data(),pipeline->exactWorkgroups,
       masked->selection,masked->slot,diag,cap);
   else
    status=mine_gfx_compute_dispatch_regions(command->value,programs.data(),regions.count,buffers.data(),buffers.size(),
       images.data(),images.size(),plan.extent.data(),plan.local.data(),diag,cap);
  }
  if(status)throw Failure{gfxStatus(status),diag&&*diag?diag:"AIR dispatch encoding failed"};
 });
}
int computeICBRange(uint64_t commandHandle,uint64_t bufferHandle,uint64_t offset,uint32_t capacity,
                    uint64_t *selection,char *diag,size_t cap) {
 if(selection)*selection=0;
 return guarded(diag,cap,[&] {
  auto command=lookup<Command>(commandHandle,Kind::Command);
  auto range=lookup<Buffer>(bufferHandle,Kind::Buffer);
  require(command->mode==4&&range->device==command->device,MINE_METAL_INVALID,
          "compute indirect range requires an active encoder and a same-device buffer");
  const int status=mine_gfx_compute_icb_range(command->value,range->value,offset,capacity,selection,diag,cap);
  if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"unable to record a compute indirect range"};
 });
}
int computeBarrier(uint64_t handle,char *diag,size_t cap) {
 return guarded(diag,cap,[&] {
  auto command=lookup<Command>(handle,Kind::Command);
  require(command->mode==4,MINE_METAL_INVALID,"compute barrier requires an active compute pass");
  const int status=mine_gfx_compute_barrier(command->value,diag,cap);
  if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"compute barrier encoding failed"};
 });
}
int computeCopyBuffer(uint64_t commandHandle,uint64_t sourceHandle,uint64_t destinationHandle,
    const mine_metal_buffer_copy *region,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  require(region,MINE_METAL_INVALID,"missing buffer blit region");
  auto command=lookup<Command>(commandHandle,Kind::Command);
  auto source=lookup<Buffer>(sourceHandle,Kind::Buffer);
  auto destination=lookup<Buffer>(destinationHandle,Kind::Buffer);
  require(command->mode==4&&source->device==command->device&&destination->device==command->device,
          MINE_METAL_INVALID,"buffer blit resources must belong to the command device");
  int status=mine_gfx_compute_copy_buffer(command->value,source->value,destination->value,
      region->source_offset,region->destination_offset,region->size,diag,cap);
  if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"buffer blit failed"};
 });
}
int computeCopy(uint64_t ch,uint64_t bh,uint64_t th,const mine_metal_image_copy*copy,char*diag,size_t cap){
 return guarded(diag,cap,[&]{
  constexpr auto baseSize=offsetof(mine_metal_image_copy,level);
  require(copy&&(copy->struct_size==baseSize||copy->struct_size==sizeof(*copy)),
      MINE_METAL_INVALID,"invalid image blit ABI");
  auto command=lookup<Command>(ch,Kind::Command);
  auto buffer=lookup<Buffer>(bh,Kind::Buffer);
  auto texture=lookup<Texture>(th,Kind::Texture);
  require(command->mode==4&&buffer->device==command->device&&texture->device==command->device,
      MINE_METAL_INVALID,"blit resources must belong to the command device");
  mine_gfx_subresource region{copy->x,copy->y,0,0};
  if(copy->struct_size==sizeof(*copy)) {
   region.level=copy->level;
   region.slice=copy->slice;
  }
  int status=mine_gfx_compute_copy_image_region(command->value,buffer->value,texture->value,copy->to_image,
      region,copy->width,copy->height,copy->offset,copy->row,copy->image_stride,diag,cap);
  if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"image blit failed"};
 });
}
int computeCopyTextureRegion(uint64_t commandHandle,uint64_t sourceHandle,uint64_t destinationHandle,
    const mine_metal_texture_copy *copy,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  require(copy,MINE_METAL_INVALID,"missing texture blit region");
  auto command=lookup<Command>(commandHandle,Kind::Command);
  auto source=lookup<Texture>(sourceHandle,Kind::Texture),destination=lookup<Texture>(destinationHandle,Kind::Texture);
  require(command->mode==4&&source->device==command->device&&destination->device==command->device,
          MINE_METAL_INVALID,"texture blit resources must belong to the command device");
  const auto region=[](mine_metal_subresource value) {
   return mine_gfx_subresource{value.x,value.y,value.level,value.slice};
  };
  int status=mine_gfx_compute_copy_texture_region(command->value,source->value,destination->value,
      region(copy->source),region(copy->destination),copy->width,copy->height,diag,cap);
  if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"texture blit failed"};
 });
}
int computeCopyTexture(uint64_t command,uint64_t source,uint64_t destination,
    uint32_t sourceX,uint32_t sourceY,uint32_t x,uint32_t y,uint32_t width,uint32_t height,char *diag,size_t cap) {
 const mine_metal_texture_copy copy{width,height,{sourceX,sourceY,0,0},{x,y,0,0}};
 return computeCopyTextureRegion(command,source,destination,&copy,diag,cap);
}
int computeMipmaps(uint64_t commandHandle,uint64_t textureHandle,char *diag,size_t cap) {
 return guarded(diag,cap,[&]{
  auto command=lookup<Command>(commandHandle,Kind::Command);
  auto texture=lookup<Texture>(textureHandle,Kind::Texture);
  require(command->mode==4&&texture->device==command->device,MINE_METAL_INVALID,"mipmap texture device mismatch");
  int status=mine_gfx_compute_mipmaps(command->value,texture->value,diag,cap);
  if(status)throw Failure{gfxStatus(status),diag&&cap&&*diag?diag:"mipmap generation failed"};
 });
}
