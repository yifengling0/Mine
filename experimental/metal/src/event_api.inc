// SPDX-License-Identifier: MIT -- timeline event leaves and logical queue scheduling.
namespace {
void activatePortableEventLocked(Event &event);

void refreshEventCompletedLocked(Device &device, Event &event) {
    if (event.portable.load()) {
        event.completedValue = shared_event::queryTimeline(*event.shared);
        return;
    }
    if (event.exportable) {
        vkcheck(device.semaphoreCounter(device.device, event.semaphore, &event.completedValue),
                "query shared Metal event timeline");
        return;
    }
    if (event.milestones.empty())
        return;
    uint64_t counter = event.completedPoint;
    if (device.semaphoreCounter(device.device, event.semaphore, &counter) != VK_SUCCESS)
        return;
    if (counter > event.completedPoint)
        event.completedPoint = counter;
    size_t retired = 0;
    while (retired < event.milestones.size() && event.milestones[retired].first <= event.completedPoint) {
        if (event.milestones[retired].second > event.completedValue)
            event.completedValue = event.milestones[retired].second;
        ++retired;
    }
    if (retired)
        event.milestones.erase(event.milestones.begin(), event.milestones.begin() + retired);
}

uint64_t &submittedValue(Event &event) {
    return event.shared ? event.shared->record->submitted : event.value;
}

VkResult waitSharedTimeline(Event &event, uint64_t point, uint64_t timeout) {
    VkSemaphoreWaitInfo wait{VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO};
    wait.semaphoreCount = 1;
    wait.pSemaphores = &event.semaphore;
    wait.pValues = &point;
    auto &device = *event.owner;
    return device.semaphoreWait(device.device, &wait, timeout);
}

void waitOnPortableFence(Command &command, shared_event::Payload &payload, uint64_t point) {
    auto &device = *command.owner;
    auto fd = shared_event::exportFence(payload, point);
    command.consumerSemaphores.reserve(1);
    VkSemaphore semaphore{};
    VkSemaphoreCreateInfo info{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO};
    vkcheck(vkCreateSemaphore(device.device, &info, nullptr, &semaphore), "create Metal event wait semaphore");
    command.consumerSemaphores.push_back(semaphore);
    VkImportSemaphoreFdInfoKHR import{VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR};
    import.semaphore = semaphore;
    import.flags = VK_SEMAPHORE_IMPORT_TEMPORARY_BIT;
    import.handleType = shared_event::syncFile;
    import.fd = fd.value;
    vkcheck(device.importSemaphoreFd(device.device, &import), "import shared Metal event wait fence");
    fd.release();
}

void publishPortableSignal(Command &command, shared_event::Payload &payload, uint64_t value) {
    try {
        VkSemaphoreGetFdInfoKHR output{VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR};
        output.semaphore = command.producerSemaphore;
        output.handleType = shared_event::syncFile;
        shared_event::Fd fd;
        auto &device = *command.owner;
        vkcheck(device.getSemaphoreFd(device.device, &output, &fd.value), "export shared Metal event signal fence");
        shared_event::publishFence(payload, value, fd.value);
    } catch (...) {
        // The queue already owns this submission. Preserve its retirement
        // resources and fail the event if we couldn't publish its dependency.
        std::atomic_ref(payload.drmRecord().failed).store(1, std::memory_order_release);
        throw;
    }
}

void submitPortableEventLocked(const std::shared_ptr<Command> &command) {
    auto &event = *command->event.event;
    auto &payload = *event.shared;
    shared_event::RecordLock lock(event.shared);
    shared_event::checkTimeline(payload);
    auto &tail = payload.record->submitted;
    const auto value = command->event.value;
    const bool advances = command->event.signal && value > tail;
    const uint64_t prior = command->event.signal
        ? (advances && tail != event.lastLocalPortableSignal ? tail : 0) : value;
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    const VkPipelineStageFlags stage = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    if (prior) {
        waitOnPortableFence(*command, payload, prior);
        submit.waitSemaphoreCount = 1;
        submit.pWaitSemaphores = command->consumerSemaphores.data();
        submit.pWaitDstStageMask = &stage;
    }
    if (advances) {
        createAvailabilitySemaphore(*command);
        submit.signalSemaphoreCount = 1;
        submit.pSignalSemaphores = &command->producerSemaphore;
    }
    submitFenceLocked(command, submit);
    if (advances) {
        publishPortableSignal(*command, payload, value);
        tail = event.lastLocalPortableSignal = value;
    }
}

void submitSharedEventLocked(const std::shared_ptr<Command> &command) {
    auto &event = *command->event.event;
    const auto value = command->event.value;
    shared_event::RecordLock lock(event.shared);
    auto &tail = submittedValue(event);
    const bool advances = command->event.signal && value > tail;
    // Once exported, signals can come from different VkQueues or processes.
    // Wait on the previous signal so they still execute in increasing order.
    const uint64_t waitPoint = command->event.signal ? (advances && event.shared ? tail : 0) : value;
    VkTimelineSemaphoreSubmitInfo timeline{VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO};
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO, &timeline};
    const VkPipelineStageFlags allStages = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    if (waitPoint) {
        timeline.waitSemaphoreValueCount = submit.waitSemaphoreCount = 1;
        timeline.pWaitSemaphoreValues = &waitPoint;
        submit.pWaitSemaphores = &event.semaphore;
        submit.pWaitDstStageMask = &allStages;
    }
    if (advances) {
        timeline.signalSemaphoreValueCount = submit.signalSemaphoreCount = 1;
        timeline.pSignalSemaphoreValues = &value;
        submit.pSignalSemaphores = &event.semaphore;
    }
    submitFenceLocked(command, submit);
    if (advances) tail = value;
}

void submitEventLocked(const std::shared_ptr<Command> &command) {
    auto &device = *command->owner;
    const auto &operation = command->event;
    auto &event = *operation.event;
    if (operation.signal && operation.value > event.value && event.shareable && !event.shared)
        activatePortableEventLocked(event);
    if (event.portable.load()) {
        submitPortableEventLocked(command);
        return;
    }
    if (event.exportable) {
        submitSharedEventLocked(command);
        return;
    }
    const bool advances = operation.signal && operation.value > event.value;
    uint64_t point = event.point;
    uint64_t waitPoint = event.point;
    if (advances) {
        if (point == UINT64_MAX)
            throw Error(MINE_GFX_FAILED, "Vulkan event timeline exhausted");
        ++point;
        if (point - event.completedPoint > device.timelineDistance) {
            refreshEventCompletedLocked(device, event);
            if (point - event.completedPoint > device.timelineDistance)
                throw Error(MINE_GFX_FAILED, "Vulkan event timeline has too many pending signals");
        }
    }
    VkTimelineSemaphoreSubmitInfo timeline{VK_STRUCTURE_TYPE_TIMELINE_SEMAPHORE_SUBMIT_INFO};
    VkSubmitInfo submit{VK_STRUCTURE_TYPE_SUBMIT_INFO};
    const VkPipelineStageFlags allStages = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
    if (advances) {
        timeline.signalSemaphoreValueCount = submit.signalSemaphoreCount = 1;
        timeline.pSignalSemaphoreValues = &point;
        submit.pSignalSemaphores = &event.semaphore;
        submit.pNext = &timeline;
    } else if (!operation.signal && operation.value) {
        // Find the smallest timeline point that satisfies operation.value; fall back
        // to event.point if already retired or equal to the latest submitted signal.
        for (const auto &entry : event.milestones) {
            if (entry.second >= operation.value) {
                waitPoint = entry.first;
                break;
            }
        }
        if (waitPoint > event.completedPoint) {
            timeline.waitSemaphoreValueCount = submit.waitSemaphoreCount = 1;
            timeline.pWaitSemaphoreValues = &waitPoint;
            submit.pWaitSemaphores = &event.semaphore;
            submit.pWaitDstStageMask = &allStages;
            submit.pNext = &timeline;
        }
    }
    // Duplicate/lower signals and value-zero waits still have a real fence,
    // preserving completion order with earlier work on the logical queue.
    submitFenceLocked(command, submit);
    if (advances) {
        event.value = operation.value;
        event.point = point;
        event.milestones.emplace_back(point, operation.value);
        event.hostChanged.notify_all();
    }
}

void failOrderedSubmission(Command &command, std::exception_ptr error = {}) {
    command.submissionError = std::move(error);
    markPassFenceSignals(command,PassFenceState::Failed);
    for (auto &leaf : command.children) {
        markPassFenceSignals(*leaf,PassFenceState::Failed);
        const auto state = leaf->state.load();
        if (state == commandQueued || state == MINE_GFX_ENCODING)
            leaf->state.store(MINE_GFX_COMMAND_FAILED);
    }
    if (!commandSubmitted(command.state.load()))
        command.state.store(MINE_GFX_COMMAND_FAILED);
}

bool advanceOrderedQueue(std::list<OrderedSubmission> &queue,
                         std::list<OrderedSubmission> &retired, bool &blockedShared) {
    bool progressed = false;
    while (!queue.empty()) {
        auto &entry = queue.front();
        const auto &root = entry.command;
        const bool compound = !root->children.empty();
        const auto &leaf = compound ? root->children[entry.next] : root;
        const auto &event = leaf->event;
        try {
            if (!passFencesReady(*leaf)) break;
            if (event.event && !event.signal) {
                shared_event::RecordLock lock(event.event->shared);
                if (event.event->portable.load())
                    shared_event::checkTimeline(*event.event->shared);
                if (event.value > submittedValue(*event.event)) {
                    blockedShared |= bool(event.event->shared);
                    break;
                }
            }
            progressed = true;
            if (event.event) {
                leaf->state.store(MINE_GFX_ENCODING);
                submitEventLocked(leaf);
                ++entry.next;
            } else if (compound) {
                entry.next = commitLeafGroup(*root,entry.next);
            } else {
                leaf->state.store(MINE_GFX_ENCODING);
                commitCommandLocked(leaf);
            }
            if (compound) {
                if (entry.next < root->children.size())
                    continue;
                root->state.store(MINE_GFX_SUBMITTED);
            }
        } catch (...) {
            progressed = true;
            failOrderedSubmission(*root, std::current_exception());
        }
        retired.splice(retired.end(), queue, queue.begin());
    }
    return progressed;
}

void drainOrderedQueues(Device &device, std::list<OrderedSubmission> &retired) {
    bool submitted = false;
    bool progressed;
    bool blockedShared;
    do {
        progressed = false;
        blockedShared = false;
        for (auto it = device.orderedQueues.begin(); it != device.orderedQueues.end();) {
            progressed |= advanceOrderedQueue(it->second, retired, blockedShared);
            if (it->second.empty())
                it = device.orderedQueues.erase(it);
            else
                ++it;
        }
        submitted |= progressed;
    } while (progressed && !device.orderedQueues.empty());
    if (!device.sharedWaitPending.exchange(blockedShared) && blockedShared)
        device.notify();
    if (submitted)
        device.orderedChanged.notify_all();
}

void pollSharedEventQueues(Device &device) {
    std::list<OrderedSubmission> retired;
    std::unique_lock<std::mutex> frames;
    if (device.video.queue)
        frames = std::unique_lock(device.video.framesMutex);
    std::lock_guard lock(device.mutex);
    if (device.sharedWaitPending.load()) drainOrderedQueues(device, retired);
}

void cancelOrderedSubmissions(Device &device) {
    decltype(device.orderedQueues) retired;
    {
        std::lock_guard lock(device.mutex);
        device.orderedClosed = true;
        device.sharedWaitPending.store(false);
        for (auto &[id, queue] : device.orderedQueues)
            for (auto &entry : queue)
                failOrderedSubmission(*entry.command);
        retired.swap(device.orderedQueues);
    }
    device.orderedChanged.notify_all();
}

void commitOrdered(mine_gfx_command &handle, uint64_t queue, int *scheduled) {
    const auto owner=commandDevice(handle);
    auto &device = *owner;
    std::list<OrderedSubmission> retired; // Release retained resources outside the queue locks.
    std::unique_lock<std::mutex> frames;
    if (device.video.queue)
        frames = std::unique_lock(device.video.framesMutex);
    std::lock_guard lock(device.mutex);
    const auto command=handle.object;
    // Independent commands can still record while this command is submitted.
    // Device::mutex serializes graph changes and acquisition of multiple leaf locks.
    std::unique_lock<std::mutex> recording;
    std::vector<std::unique_lock<std::mutex>> childRecordings;
    if (command->compute) recording=std::unique_lock(command->compute->recordingMutex);
    for (const auto &leaf : command->children)
        if (leaf->compute) childRecordings.emplace_back(leaf->compute->recordingMutex);
    if (!command->hasEvent() && !command->hasPassFence() && !device.orderedQueues.contains(queue)) {
        commitCommandLocked(command);
        if (scheduled) *scheduled = 1;
        return;
    }
    need(!device.orderedClosed, "event submissions require a live device");
    need(command->state.load() == MINE_GFX_ENCODING, "command already committed");
    for (const auto &leaf : command->children)
        need(leaf->state.load() == MINE_GFX_ENCODING, "compound child is already committed");
    auto [it, inserted] = device.orderedQueues.try_emplace(queue);
    try {
        it->second.push_back({command, 0});
    } catch (...) {
        if (inserted) device.orderedQueues.erase(it);
        throw;
    }
    try {
        preparePassFences(*command);
    } catch (...) {
        auto failure=std::current_exception();
        it->second.pop_back();
        if (inserted) device.orderedQueues.erase(it);
        failOrderedSubmission(*command,failure);
        std::rethrow_exception(failure);
    }
    // Ordered submission temporarily returns a ready leaf to ENCODING for the
    // Vulkan recorder. Guest encoders must remain closed until it finishes.
    if (command->compute) command->compute->recordingClosed=true;
    command->state.store(commandQueued);
    for (const auto &leaf : command->children) {
        if (leaf->compute) leaf->compute->recordingClosed=true;
        leaf->state.store(commandQueued);
    }
    drainOrderedQueues(device, retired);
    if (command->submissionError)
        std::rethrow_exception(command->submissionError);
    if (scheduled) *scheduled = commandSubmitted(command->state.load());
}

void waitForCommandSubmission(const std::shared_ptr<Command> &command, uint64_t timeout) {
    auto &device = *command->owner;
    std::unique_lock lock(device.mutex);
    auto scheduled = [&] { return command->state.load() != commandQueued; };
    if (!scheduled()) {
        if (timeout == UINT64_MAX) {
            device.orderedChanged.wait(lock, scheduled);
        } else {
            const auto now = Clock::now();
            const auto limit = std::chrono::duration_cast<std::chrono::nanoseconds>(
                Clock::time_point::max() - now).count();
            const auto duration = std::chrono::nanoseconds(std::min(timeout, uint64_t(limit)));
            if (!device.orderedChanged.wait_until(lock, now + duration, scheduled))
                throw Error(MINE_GFX_TIMEOUT, "command is waiting for Metal synchronization to be scheduled");
        }
    }
    if (command->submissionError)
        std::rethrow_exception(command->submissionError);
    const auto state = command->state.load();
    need(state != MINE_GFX_ENCODING, "command not committed");
    if (!commandSubmitted(state))
        throw Error(MINE_GFX_FAILED, "command submission failed");
}

std::shared_ptr<Event> createEvent(const std::shared_ptr<Device> &device, bool shared) {
    if (!device->timelineDistance || !device->semaphoreCounter)
        throw Error(MINE_GFX_UNSUPPORTED, "Vulkan timeline semaphores are unavailable on this device");
    auto event = std::make_shared<Event>();
    event->owner = device;
    event->shareable = shared;
    event->exportable = shared && device->sharedTimeline;
    VkExportSemaphoreCreateInfo external{VK_STRUCTURE_TYPE_EXPORT_SEMAPHORE_CREATE_INFO};
    external.handleTypes = shared_event::opaqueFd;
    VkSemaphoreTypeCreateInfo type{VK_STRUCTURE_TYPE_SEMAPHORE_TYPE_CREATE_INFO};
    type.semaphoreType = VK_SEMAPHORE_TYPE_TIMELINE;
    type.pNext = event->exportable ? &external : nullptr;
    VkSemaphoreCreateInfo info{VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO, &type};
    vkcheck(vkCreateSemaphore(device->device, &info, nullptr, &event->semaphore), "create event timeline");
    return event;
}

std::shared_ptr<shared_event::Payload> createEventPayload(Event &event, std::shared_ptr<shared_event::Fd> drm) {
    auto &device = *event.owner;
    auto payload = std::make_shared<shared_event::Payload>();
    if (drm) {
        shared_event::createDrmTimeline(*payload, std::move(drm));
        payload->recordSize = sizeof(shared_event::PortableRecord);
    }
    payload->memory.value = memfd_create("mine-metal-event", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    shared_event::requireSystem(payload->memory.value >= 0 &&
        !ftruncate(payload->memory.value, payload->recordSize) &&
        !fcntl(payload->memory.value, F_ADD_SEALS, shared_event::sizeSeals),
        "create shared Metal event state");
    shared_event::mapRecord(*payload);
    shared_event::initializeRecord(*payload, device.eventDeviceId, device.eventDriverId, event.value);
    if (payload->portable()) {
        payload->drmRecord().renderMajor = device.drm.renderMajor;
        payload->drmRecord().renderMinor = device.drm.renderMinor;
    }
    return payload;
}

void installEventPayload(Event &event, std::shared_ptr<shared_event::Payload> payload) {
    auto &device = *event.owner;
    event.shared = std::move(payload);
    event.portable.store(event.shared->portable());
    event.hostChanged.notify_all();
    if (!device.orderedQueues.empty()) {
        device.sharedWaitPending.store(true);
        device.notify();
    }
}

void activatePortableEventLocked(Event &event) {
    if (event.portableUnavailable) return;
    auto &device = *event.owner;
    auto fd = device.sharedSyncFile && device.drm.hasRender
        ? shared_event::timelineDevice(device.drm.renderMajor, device.drm.renderMinor) : nullptr;
    if (!fd) {
        event.portableUnavailable = true;
        return;
    }
    // Choose the transport before the first GPU signal. Seeding from a
    // previously submitted tail would hide earlier pending signal values.
    auto payload = createEventPayload(event, std::move(fd));
    if (event.value) shared_event::signalTimeline(*payload, event.value);
    installEventPayload(event, std::move(payload));
}

std::shared_ptr<shared_event::Payload> exportEvent(Event &event) {
    auto &device = *event.owner;
    std::lock_guard lock(device.mutex);
    if (!event.shareable)
        throw Error(MINE_GFX_INVALID, "a device-local Metal event cannot be exported");
    if (event.shared) return event.shared;
    activatePortableEventLocked(event);
    if (event.shared) return event.shared;
    if (!event.exportable)
        throw Error(MINE_GFX_UNSUPPORTED, "device cannot export a shared Metal event timeline");
    auto payload = createEventPayload(event, {});
    VkSemaphoreGetFdInfoKHR info{VK_STRUCTURE_TYPE_SEMAPHORE_GET_FD_INFO_KHR};
    info.semaphore = event.semaphore;
    info.handleType = shared_event::opaqueFd;
    vkcheck(device.getSemaphoreFd(device.device, &info, &payload->syncFd.value),
            "export shared Metal event timeline");
    installEventPayload(event, std::move(payload));
    return event.shared;
}

void setSharedValue(Event &event, uint64_t value) {
    auto &device = *event.owner;
    std::list<OrderedSubmission> retired;
    for (;;) {
        uint64_t prior = 0;
        std::shared_ptr<shared_event::Payload> portable;
        {
            std::unique_lock<std::mutex> frames;
            if (device.video.queue)
                frames = std::unique_lock(device.video.framesMutex);
            std::lock_guard deviceLock(device.mutex);
            {
                shared_event::RecordLock sharedLock(event.shared);
                refreshEventCompletedLocked(device, event);
                if (value <= event.completedValue) return;
                if (event.destroyed || device.orderedClosed)
                    throw Error(MINE_GFX_FAILED, "shared Metal event is closed");
                auto &tail = submittedValue(event);
                if (event.portable.load()) portable = event.shared;
                if (tail <= event.completedValue) {
                    if (portable) {
                        shared_event::signalTimeline(*portable, value);
                    } else {
                        VkSemaphoreSignalInfo signal{VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO};
                        signal.semaphore = event.semaphore;
                        signal.value = value;
                        vkcheck(device.semaphoreSignal(device.device, &signal), "signal shared Metal event from host");
                    }
                    tail = value;
                } else {
                    // Host signals cannot pass GPU signals already in flight.
                    prior = tail;
                }
            }
            if (!prior) {
                drainOrderedQueues(device, retired);
                return;
            }
        }
        auto result = portable ? shared_event::waitTimeline(*portable, prior, 100'000'000)
                               : waitSharedTimeline(event, prior, 100'000'000);
        if (result != VK_TIMEOUT) vkcheck(result, "wait for earlier shared Metal event signal");
    }
}

void waitSharedValue(Event &event, uint64_t value, uint64_t timeout, uint64_t *signaled) {
    auto &device = *event.owner;
    const auto start = Clock::now();
    for (;;) {
        std::shared_ptr<shared_event::Payload> portable;
        {
            std::lock_guard lock(device.mutex);
            refreshEventCompletedLocked(device, event);
            if (signaled) *signaled = event.completedValue;
            if (event.completedValue >= value) return;
            if (event.destroyed || device.orderedClosed)
                throw Error(MINE_GFX_FAILED, "shared Metal event closed before reaching target value");
            shared_event::RecordLock sharedLock(event.shared);
            if (event.portable.load()) portable = event.shared;
        }
        constexpr uint64_t closureCheck = 100'000'000;
        uint64_t waitNs = closureCheck;
        if (timeout != UINT64_MAX) {
            const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
            if (uint64_t(elapsed) >= timeout)
                throw Error(MINE_GFX_TIMEOUT, "shared Metal event wait timed out");
            waitNs = std::min(timeout - uint64_t(elapsed), closureCheck);
        }
        auto result = portable ? shared_event::waitTimeline(*portable, value, waitNs)
                               : waitSharedTimeline(event, value, waitNs);
        if (result != VK_TIMEOUT) vkcheck(result, "wait on shared Metal event timeline");
    }
}
} // namespace

extern "C" int mine_gfx_queue_marker(mine_gfx_device *handle, uint64_t queue,
                                     mine_gfx_command **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && out, "invalid queue marker");
        const auto &device = handle->object;
        std::lock_guard lock(device->mutex);
        // With no earlier work to order against, the empty buffer is already complete.
        if (device->pending.empty() && !device->orderedQueues.contains(queue)) return;
        auto marker = std::make_shared<Command>();
        marker->owner = device;
        marker->queueMarker = true;
        *out = new mine_gfx_command{std::move(marker)};
        device->stats.command_creates++;
    });
}

extern "C" int mine_gfx_event_create(mine_gfx_device *handle, mine_gfx_event **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && out, "invalid event creation arguments");
        *out = new mine_gfx_event{createEvent(handle->object, false)};
    });
}

extern "C" int mine_gfx_shared_event_create(mine_gfx_device *handle, mine_gfx_event **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && out, "invalid shared event creation arguments");
        *out = new mine_gfx_event{createEvent(handle->object, true)};
    });
}

extern "C" int mine_gfx_event_handle_create(mine_gfx_event *event, mine_gfx_event_handle **out,
                                             char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(event && out, "invalid shared event handle creation arguments");
        need(event->object->shareable, "a device-local Metal event cannot be shared");
        *out = new mine_gfx_event_handle{event->object, {}};
    });
}

extern "C" int mine_gfx_event_handle_encode(mine_gfx_event_handle *handle, void *bytes, size_t size,
                                             char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(handle && bytes && size == MINE_GFX_EVENT_TOKEN_SIZE, "invalid shared event capability output");
        auto payload = handle->local ? exportEvent(*handle->local) : handle->imported;
        auto token = shared_event::Broker::instance().encode(payload);
        std::memcpy(bytes, token.data(), token.size());
    });
}

extern "C" int mine_gfx_event_handle_decode(const void *bytes, size_t size, mine_gfx_event_handle **out,
                                             char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(bytes && out && size == MINE_GFX_EVENT_TOKEN_SIZE, "invalid shared event capability input");
        shared_event::Token token;
        std::memcpy(token.data(), bytes, token.size());
        *out = new mine_gfx_event_handle{{}, shared_event::receive(token)};
    });
}

extern "C" int mine_gfx_event_handle_open(mine_gfx_device *handle, mine_gfx_event_handle *source,
                                           mine_gfx_event **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && source && out, "invalid shared event handle open arguments");
        auto &device = *handle->object;
        if (source->local && source->local->owner.get() == &device) {
            auto alias = std::make_unique<mine_gfx_event>(mine_gfx_event{source->local});
            std::lock_guard lock(device.mutex);
            ++source->local->handles;
            source->local->destroyed = false;
            *out = alias.release();
            return;
        }
        auto payload = source->local ? exportEvent(*source->local) : source->imported;
        if (payload->portable()) {
            if (!device.sharedSyncFile)
                throw Error(MINE_GFX_UNSUPPORTED, "device cannot import and export shared Metal GPU fences");
            auto event = std::make_shared<Event>();
            event->owner = handle->object;
            event->shareable = true;
            event->shared = std::move(payload);
            event->portable.store(true);
            *out = new mine_gfx_event{std::move(event)};
            return;
        }
        if (!device.sharedTimeline || payload->record->device != device.eventDeviceId ||
            payload->record->driver != device.eventDriverId)
            throw Error(MINE_GFX_UNSUPPORTED, "shared Metal event requires a compatible Vulkan device and driver");
        auto event = createEvent(handle->object, true);
        shared_event::Fd fd(fcntl(payload->syncFd.value, F_DUPFD_CLOEXEC, 0));
        shared_event::requireSystem(fd.value >= 0, "duplicate shared Metal event semaphore");
        VkImportSemaphoreFdInfoKHR info{VK_STRUCTURE_TYPE_IMPORT_SEMAPHORE_FD_INFO_KHR};
        info.semaphore = event->semaphore;
        info.handleType = shared_event::opaqueFd;
        info.fd = fd.value;
        vkcheck(device.importSemaphoreFd(device.device, &info), "import shared Metal event timeline");
        fd.release(); // Vulkan owns the descriptor after a successful import.
        event->shared = std::move(payload);
        *out = new mine_gfx_event{std::move(event)};
    });
}

extern "C" void mine_gfx_event_handle_destroy(mine_gfx_event_handle *handle) { delete handle; }

extern "C" void mine_gfx_event_destroy(mine_gfx_event *event) {
    if (!event) return;
    if (event->object && event->object->owner) {
        std::lock_guard lock(event->object->owner->mutex);
        if (--event->object->handles == 0) {
            event->object->destroyed = true;
            event->object->hostChanged.notify_all();
        }
    }
    delete event;
}

extern "C" int mine_gfx_event_get_value(mine_gfx_event *handle, uint64_t *value,
                                        char *diag, size_t cap) {
    if (value) *value = 0;
    return guarded(diag, cap, [&] {
        need(handle && value, "invalid event get_value arguments");
        auto event = handle->object;
        auto &device = *event->owner;
        std::lock_guard lock(device.mutex);
        refreshEventCompletedLocked(device, *event);
        *value = event->completedValue;
    });
}

extern "C" int mine_gfx_event_set_value(mine_gfx_event *handle, uint64_t value,
                                        char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(handle, "invalid event set_value arguments");
        auto event = handle->object;
        if (event->exportable || event->portable.load()) {
            setSharedValue(*event, value);
            return;
        }
        auto &device = *event->owner;
        std::list<OrderedSubmission> retired;
        std::unique_lock<std::mutex> frames;
        if (device.video.queue)
            frames = std::unique_lock(device.video.framesMutex);
        std::unique_lock lock(device.mutex);
        if (event->portable.load()) {
            lock.unlock();
            if (frames.owns_lock()) frames.unlock();
            setSharedValue(*event, value);
            return;
        }
        refreshEventCompletedLocked(device, *event);
        if (value <= event->completedValue)
            return;
        uint64_t targetPoint = event->point;
        if (value > event->value) {
            if (targetPoint == UINT64_MAX)
                throw Error(MINE_GFX_FAILED, "Vulkan event timeline exhausted");
            ++targetPoint;
        }
        if (targetPoint > event->completedPoint && device.semaphoreSignal) {
            VkSemaphoreSignalInfo signal{VK_STRUCTURE_TYPE_SEMAPHORE_SIGNAL_INFO};
            signal.semaphore = event->semaphore;
            signal.value = targetPoint;
            vkcheck(device.semaphoreSignal(device.device, &signal), "signal event timeline from host");
            event->completedPoint = targetPoint;
        }
        if (value > event->value) {
            event->value = value;
            event->point = targetPoint;
        }
        event->completedValue = value;
        // Retire milestones up to this value since the host signal covers them.
        event->milestones.erase(
            std::remove_if(event->milestones.begin(), event->milestones.end(),
                           [&](const auto &m) { return m.second <= value; }),
            event->milestones.end());
        event->hostChanged.notify_all();
        drainOrderedQueues(device, retired);
    });
}

extern "C" int mine_gfx_event_wait_value(mine_gfx_event *handle, uint64_t value,
                                         uint64_t timeout, uint64_t *signaled,
                                         char *diag, size_t cap) {
    if (signaled) *signaled = 0;
    return guarded(diag, cap, [&] {
        need(handle, "invalid event wait_value arguments");
        auto event = handle->object;
        if (event->exportable || event->portable.load()) {
            waitSharedValue(*event, value, timeout, signaled);
            return;
        }
        auto &device = *event->owner;
        const bool infinite = timeout == UINT64_MAX;
        const auto start = Clock::now();
        while (true) {
            uint64_t waitPoint = 0;
            {
                std::unique_lock lock(device.mutex);
                if (event->portable.load()) {
                    lock.unlock();
                    const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(
                        Clock::now() - start).count();
                    const uint64_t remaining = infinite ? UINT64_MAX : timeout - std::min(timeout, uint64_t(elapsed));
                    waitSharedValue(*event, value, remaining, signaled);
                    return;
                }
                refreshEventCompletedLocked(device, *event);
                if (event->completedValue >= value) {
                    if (signaled) *signaled = event->completedValue;
                    return;
                }
                if (event->destroyed || device.orderedClosed) {
                    if (signaled) *signaled = event->completedValue;
                    throw Error(MINE_GFX_FAILED, "Metal shared event closed before reaching target value");
                }
                if (event->value >= value) {
                    waitPoint = event->point;
                    for (const auto &entry : event->milestones) {
                        if (entry.second >= value) {
                            waitPoint = entry.first;
                            break;
                        }
                    }
                } else {
                    // No GPU/CPU signal >= value has been submitted yet; wait on hostChanged.
                    if (infinite) {
                        event->hostChanged.wait(lock, [&] {
                            return event->value >= value || event->completedValue >= value || event->portable.load() ||
                                   event->destroyed || device.orderedClosed;
                        });
                    } else {
                        const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(
                            Clock::now() - start).count();
                        if (elapsed >= 0 && uint64_t(elapsed) >= timeout) {
                            if (signaled) *signaled = event->completedValue;
                            throw Error(MINE_GFX_TIMEOUT, "Metal shared event wait timed out");
                        }
                        const uint64_t rem = timeout - uint64_t(elapsed);
                        const auto limit = std::chrono::duration_cast<std::chrono::nanoseconds>(
                            Clock::time_point::max() - Clock::now()).count();
                        const auto waitDur = std::chrono::nanoseconds(std::min(rem, uint64_t(limit)));
                        if (!event->hostChanged.wait_for(lock, waitDur, [&] {
                                return event->value >= value || event->completedValue >= value || event->portable.load() ||
                                       event->destroyed || device.orderedClosed;
                            })) {
                            refreshEventCompletedLocked(device, *event);
                            if (event->completedValue >= value) {
                                if (signaled) *signaled = event->completedValue;
                                return;
                            }
                            if (signaled) *signaled = event->completedValue;
                            throw Error(MINE_GFX_TIMEOUT, "Metal shared event wait timed out");
                        }
                    }
                    continue;
                }
            }
            // A GPU signal for waitPoint is already submitted; wait on Vulkan timeline semaphore
            // without holding device.mutex.
            if (!device.semaphoreWait)
                throw Error(MINE_GFX_UNSUPPORTED, "vkWaitSemaphores unavailable");
            uint64_t waitNs = UINT64_MAX;
            if (!infinite) {
                const auto elapsed = std::chrono::duration_cast<std::chrono::nanoseconds>(
                    Clock::now() - start).count();
                if (elapsed >= 0 && uint64_t(elapsed) >= timeout) {
                    std::lock_guard lock(device.mutex);
                    refreshEventCompletedLocked(device, *event);
                    if (signaled) *signaled = event->completedValue;
                    if (event->completedValue >= value) return;
                    throw Error(MINE_GFX_TIMEOUT, "Metal shared event wait timed out");
                }
                waitNs = timeout - uint64_t(elapsed);
            }
            VkSemaphoreWaitInfo waitInfo{VK_STRUCTURE_TYPE_SEMAPHORE_WAIT_INFO};
            waitInfo.semaphoreCount = 1;
            waitInfo.pSemaphores = &event->semaphore;
            waitInfo.pValues = &waitPoint;
            const VkResult res = device.semaphoreWait(device.device, &waitInfo, waitNs);
            if (res == VK_TIMEOUT) {
                std::lock_guard lock(device.mutex);
                refreshEventCompletedLocked(device, *event);
                if (signaled) *signaled = event->completedValue;
                if (event->completedValue >= value) return;
                throw Error(MINE_GFX_TIMEOUT, "Metal shared event wait timed out");
            }
            if (res != VK_SUCCESS)
                vkcheck(res, "wait on event timeline");
        }
    });
}

extern "C" int mine_gfx_event_command(mine_gfx_event *handle, uint64_t value, int signal,
                                     mine_gfx_command **out, char *diag, size_t cap) {
    if (out) *out = nullptr;
    return guarded(diag, cap, [&] {
        need(handle && out && (signal == 0 || signal == 1), "invalid event command arguments");
        auto command = std::make_shared<Command>();
        command->owner = handle->object->owner;
        command->event = {handle->object, value, signal != 0};
        auto result = std::make_unique<mine_gfx_command>(command);
        {
            std::lock_guard lock(command->owner->mutex);
            command->owner->stats.command_creates++;
        }
        *out = result.release();
    });
}

extern "C" int mine_gfx_command_commit(mine_gfx_command *command, char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(command, "null command");
        commitOrdered(*command, 0, nullptr);
    });
}

extern "C" int mine_gfx_pass_fence_create(mine_gfx_device *device,mine_gfx_pass_fence **out,
                                           char *diag,size_t cap) {
    if (out) *out=nullptr;
    return guarded(diag,cap,[&] {
        need(device&&out,"invalid Metal pass fence creation");
        auto fence=std::make_shared<PassFence>();
        fence->owner=device->object;
        *out=new mine_gfx_pass_fence{std::move(fence)};
    });
}

extern "C" void mine_gfx_pass_fence_destroy(mine_gfx_pass_fence *fence) { delete fence; }

extern "C" int mine_gfx_pass_fence_encode(mine_gfx_command *handle,mine_gfx_pass_fence *fenceHandle,
                                           uint32_t stages,int update,char *diag,size_t cap) {
    return guarded(diag,cap,[&] {
        need(handle&&fenceHandle&&stages&&(update==0||update==1),"invalid Metal pass fence operation");
        auto device=commandDevice(*handle);
        const auto &fence=fenceHandle->object;
        std::lock_guard lock(device->mutex);
        std::lock_guard graph(handle->graphMutex);
        auto root=handle->object;
        auto pass=activeCommand(root);
        std::unique_lock<std::mutex> recording;
        if (pass->compute) recording=std::unique_lock(pass->compute->recordingMutex);
        need(fence->owner==device && root->state.load()==MINE_GFX_ENCODING &&
             pass->state.load()==MINE_GFX_ENCODING,"Metal fence requires an encoding pass on its device");
        if (pass->renderPass) {
            need(!(stages&~(MINE_GFX_FENCE_VERTEX|MINE_GFX_FENCE_FRAGMENT)),"invalid Metal render fence stages");
        } else {
            need(pass->compute&&(stages==MINE_GFX_FENCE_COMPUTE||stages==MINE_GFX_FENCE_BLIT),
                 "Metal fence requires a render, compute or blit pass");
            if (pass->compute->encoderBegin) {
                // Adjacent unfenced encoders normally share a compute leaf.
                // Keep the completed prefix independent if this encoder adds
                // a fence, including operations already encoded in it.
                auto &operations=pass->compute->operations;
                const auto begin=operations.begin()+pass->compute->encoderBegin;
                auto current=makeComputeLeaf(device);
                current->compute->operations.reserve(operations.end()-begin);
                current->passFences.reserve(1);
                appendLeafLocked(*handle,current);
                std::move(begin,operations.end(),std::back_inserter(current->compute->operations));
                operations.erase(begin,operations.end());
                std::atomic_store(&pass->computeOutput,lastComputeOutput(*pass->compute));
                std::atomic_store(&current->computeOutput,lastComputeOutput(*current->compute));
                ++device->stats.command_creates;
                pass=std::move(current);
            }
        }
        // A wait followed by an update is legal. Updating before a wait in
        // this same pass would make the command wait for its own completion.
        for (auto i=pass->passFences.rbegin();i!=pass->passFences.rend();++i) {
            if (i->fence!=fence) continue;
            need(update||!i->update,"Metal fence cannot be waited on after updating it in the same pass");
            if (i->update==bool(update)) {
                i->stages|=stages;
                return;
            }
            break;
        }
        pass->passFences.push_back({fence,{},stages,bool(update)});
        if (pass!=handle->object) handle->object->sequenceHasPassFence=true;
    });
}

extern "C" int mine_gfx_command_commit_ordered(mine_gfx_command *command, uint64_t queue,
                                               int *scheduled, char *diag, size_t cap) {
    if (scheduled) *scheduled = 0;
    return guarded(diag, cap, [&] {
        need(command && scheduled, "invalid ordered command submission arguments");
        commitOrdered(*command, queue, scheduled);
    });
}

extern "C" int mine_gfx_command_wait_scheduled(mine_gfx_command *command, uint64_t timeout,
                                               char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(command, "null command");
        waitForCommandSubmission(command->object, timeout);
    });
}

extern "C" int mine_gfx_command_expire_deferred(mine_gfx_command *handle, char *diag, size_t cap) {
    return guarded(diag, cap, [&] {
        need(handle, "null command");
        auto command = handle->object;
        auto &device = *command->owner;
        std::list<OrderedSubmission> retired;
        std::unique_lock<std::mutex> frames;
        if (device.video.queue)
            frames = std::unique_lock(device.video.framesMutex);
        std::lock_guard lock(device.mutex);
        if (command->submissionError)
            std::rethrow_exception(command->submissionError);
        const auto state = command->state.load();
        if (commandSubmitted(state))
            return;
        if (state == MINE_GFX_COMMAND_FAILED)
            throw Error(MINE_GFX_FAILED, "command submission failed");
        need(state == commandQueued, "command was not committed for ordered submission");
        for (auto it = device.orderedQueues.begin(); it != device.orderedQueues.end(); ++it) {
            auto &queue = it->second;
            const auto entry = std::find_if(queue.begin(), queue.end(),
                [&](const auto &submission) { return submission.command == command; });
            if (entry == queue.end()) continue;
            auto error = std::make_exception_ptr(Error(MINE_GFX_TIMEOUT, "Metal synchronization scheduling deadline expired"));
            failOrderedSubmission(*command, error);
            retired.splice(retired.end(), queue, entry);
            if (queue.empty()) device.orderedQueues.erase(it);
            device.orderedChanged.notify_all();
            drainOrderedQueues(device, retired);
            std::rethrow_exception(error);
        }
        throw Error(MINE_GFX_INVALID, "command is not a deferred submission root");
    });
}
