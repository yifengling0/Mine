// SPDX-License-Identifier: MIT -- ARM64 AVFoundation host-call table.
{"_mine_host_asset_reader_probe", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_probe)>(
            asset_reader_symbol("_mine_host_asset_reader_probe"));
        auto *tracks = outputPointer<uint64_t>(cpu, s.x[1]);
        auto *count = outputPointer<uint32_t>(cpu, s.x[2]);
        if (!tracks || !count) { s.x[0] = MINE_READER_INVALID; return; }
        *tracks = 0;
        mine_reader_track *native = nullptr;
        int result = call(int(s.x[0]), &native, count);
        MediaBytes owner{native};
        if (!result) *tracks = copyMediaBytes(cpu, native, size_t(*count) * sizeof(*native));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_tags", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_tags)>(
            asset_reader_symbol("_mine_host_asset_reader_tags"));
        auto *out = outputPointer<uint64_t>(cpu, s.x[2]);
        auto *length = outputPointer<uint64_t>(cpu, s.x[3]);
        if (!out || !length) { s.x[0] = MINE_READER_INVALID; return; }
        *out = 0;
        void *bytes = nullptr;
        int result = call(int(s.x[0]), int(s.x[1]), &bytes, length);
        MediaBytes owner{bytes};
        if (!result) *out = copyMediaBytes(cpu, bytes, *length);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_track_format", [](Cpu &cpu, State &s) {
    openAssetReaderTable<void>(cpu,s,"_mine_host_asset_reader_track_format_with_hdr",false);
}},
{"_mine_host_asset_reader_track_format_with_hdr", [](Cpu &cpu, State &s) {
    openAssetReaderTable<void>(cpu,s,"_mine_host_asset_reader_track_format_with_hdr",true);
}},
{"_mine_host_asset_reader_sample_table", [](Cpu &cpu, State &s) {
    openAssetReaderTable<mine_reader_sample>(cpu,s,"_mine_host_asset_reader_sample_table_with_hdr",false);
}},
{"_mine_host_asset_reader_sample_table_with_hdr", [](Cpu &cpu, State &s) {
    openAssetReaderTable<mine_reader_sample>(cpu,s,"_mine_host_asset_reader_sample_table_with_hdr",true);
}},
{"_mine_host_asset_reader_video_open", [](Cpu &cpu, State &s) {
    openAssetReaderVideo(cpu,s,false);
}},
{"_mine_host_asset_reader_video_open_with_hdr", [](Cpu &cpu, State &s) {
    openAssetReaderVideo(cpu,s,true);
}},
{"_mine_host_asset_reader_video_seek", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_video_seek)>(
            asset_reader_symbol("_mine_host_asset_reader_video_seek"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_video_close)>(
            asset_reader_symbol("_mine_host_asset_reader_video_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        mine_reader_time start;
        std::memcpy(&start, &s.x[1], sizeof(start));
        const int result = call(session->owner.get(), start);
        cpu.release(session->packet); session->packet = 0;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_video_next", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_video_next)>(
            asset_reader_symbol("_mine_host_asset_reader_video_next"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_video_close)>(
            asset_reader_symbol("_mine_host_asset_reader_video_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto *out = outputPointer<mine_reader_video_packet>(cpu, s.x[1]);
        if (!out) { s.x[0] = MINE_READER_INVALID; return; }
        cpu.release(session->packet); session->packet = 0;
        mine_reader_video_packet value{};
        int result = call(session->owner.get(), &value);
        if (!result) {
            session->packet = copyMediaBytes(cpu, value.data, value.length);
            value.data = reinterpret_cast<decltype(value.data)>(session->packet);
        }
        *out = value;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_video_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_video_close)>(
        asset_reader_symbol("_mine_host_asset_reader_video_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_asset_reader_h264_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_h264_open)>(
            asset_reader_symbol("_mine_host_asset_reader_h264_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_h264_close)>(
            asset_reader_symbol("_mine_host_asset_reader_h264_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[2]);
        if (!token) { s.x[0] = MINE_READER_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        auto *config = outputPointer<mine_reader_h264_config>(cpu, s.x[3]);
        if (!config) { s.x[0] = MINE_READER_INVALID; return; }
        mine_reader_h264_config value{};
        const int result = call(int(s.x[0]), int(s.x[1]), &native, &value);
        if (!result) {
            *token = cpu.storeAsset(native, close);
            try {
                auto *session = cpu.findAsset(*token, close);
                session->configuration = copyMediaBytes(cpu, value.avcc, value.length);
                value.avcc = reinterpret_cast<const uint8_t *>(session->configuration);
                *config = value;
            } catch (...) { cpu.closeAsset(*token, close); *token = 0; throw; }
        }
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_h264_seek", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_h264_seek)>(
            asset_reader_symbol("_mine_host_asset_reader_h264_seek"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_h264_close)>(
            asset_reader_symbol("_mine_host_asset_reader_h264_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        mine_reader_time start;
        std::memcpy(&start, &s.x[1], sizeof(start));
        const int result = call(session->owner.get(), start);
        cpu.release(session->packet); session->packet = 0;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_h264_next", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_h264_next)>(
            asset_reader_symbol("_mine_host_asset_reader_h264_next"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_h264_close)>(
            asset_reader_symbol("_mine_host_asset_reader_h264_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto *out = outputPointer<mine_reader_h264_packet>(cpu, s.x[1]);
        if (!out) { s.x[0] = MINE_READER_INVALID; return; }
        cpu.release(session->packet); session->packet = 0;
        mine_reader_h264_packet value{};
        int result = call(session->owner.get(), &value);
        if (!result) {
            session->packet = copyMediaBytes(cpu, value.data, value.length);
            value.data = reinterpret_cast<decltype(value.data)>(session->packet);
        }
        *out = value;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_h264_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_h264_close)>(
        asset_reader_symbol("_mine_host_asset_reader_h264_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_asset_reader_audio_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_audio_open)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_audio_close)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[4]);
        if (!token) { s.x[0] = MINE_READER_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(int(s.x[0]), int(s.x[1]), uint32_t(s.x[2]), uint32_t(s.x[3]), &native, outputPointer<mine_reader_audio_info>(cpu, s.x[5]));
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_audio_range", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_audio_range)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_range"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_audio_close)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        const int result = call(session->owner.get(), int64_t(s.x[1]), int64_t(s.x[2]));
        cpu.release(session->packet); session->packet = 0;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_audio_next", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_audio_next)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_next"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_audio_close)>(
            asset_reader_symbol("_mine_host_asset_reader_audio_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto *out = outputPointer<mine_reader_audio_frame>(cpu, s.x[1]);
        if (!out) { s.x[0] = MINE_READER_INVALID; return; }
        cpu.release(session->packet); session->packet = 0;
        mine_reader_audio_frame value{};
        int result = call(session->owner.get(), &value);
        if (!result) {
            session->packet = copyMediaBytes(cpu, value.samples, size_t(value.frames) * value.channels * sizeof(float));
            value.samples = reinterpret_cast<decltype(value.samples)>(session->packet);
        }
        *out = value;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_audio_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_audio_close)>(
        asset_reader_symbol("_mine_host_asset_reader_audio_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_asset_reader_text_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_text_open)>(
            asset_reader_symbol("_mine_host_asset_reader_text_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_text_close)>(
            asset_reader_symbol("_mine_host_asset_reader_text_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[2]);
        if (!token) { s.x[0] = MINE_READER_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(int(s.x[0]), int(s.x[1]), &native);
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_text_next", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_text_next)>(
            asset_reader_symbol("_mine_host_asset_reader_text_next"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_text_close)>(
            asset_reader_symbol("_mine_host_asset_reader_text_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto *out = outputPointer<mine_reader_text_packet>(cpu, s.x[1]);
        if (!out) { s.x[0] = MINE_READER_INVALID; return; }
        cpu.release(session->packet); session->packet = 0;
        mine_reader_text_packet value{};
        int result = call(session->owner.get(), &value);
        if (!result) {
            session->packet = copyMediaBytes(cpu, value.bytes, value.length);
            value.bytes = reinterpret_cast<decltype(value.bytes)>(session->packet);
        }
        *out = value;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_text_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_text_close)>(
        asset_reader_symbol("_mine_host_asset_reader_text_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_asset_reader_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_open)>(
            asset_reader_symbol("_mine_host_asset_reader_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[2]);
        if (!token) { s.x[0] = MINE_READER_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(int(s.x[0]), int(s.x[1]), &native);
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_open_packed_prores", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_open_packed_prores)>(
            asset_reader_symbol("_mine_host_asset_reader_open_packed_prores"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[3]);
        if (!token) { s.x[0] = MINE_READER_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(int(s.x[0]), int(s.x[1]), uint32_t(s.x[2]), &native);
        if (!result) *token = cpu.storeAsset(native, close);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_next", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_next)>(
            asset_reader_symbol("_mine_host_asset_reader_next"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        const int result = call(session->owner.get(), outputPointer<mine_reader_frame>(cpu, s.x[1]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_ranges", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_ranges)>(
            asset_reader_symbol("_mine_host_asset_reader_ranges"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        const uint32_t count = uint32_t(s.x[2]);
        const auto *ranges = count ? static_cast<const mine_reader_range *>(cpu.readable(s.x[1], size_t(count) * sizeof(mine_reader_range))) : nullptr;
        const int result = call(session->owner.get(), ranges, count);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_copy", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_copy)>(
            asset_reader_symbol("_mine_host_asset_reader_copy"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto planes = outputPlanes<mine_reader_plane>(cpu, s.x[1]);
        const int result = call(session->owner.get(), planes.data());
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
        asset_reader_symbol("_mine_host_asset_reader_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_asset_reader_copy_image", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_copy_image)>(
            asset_reader_symbol("_mine_host_asset_reader_copy_image"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto planes = outputPlanes<mine_reader_plane>(cpu, s.x[2]);
        s.x[0] = call(session->owner.get(), uint32_t(s.x[1]), planes.data());
    });
}},
{"_mine_host_asset_reader_bitmap", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_bitmap)>(
            asset_reader_symbol("_mine_host_asset_reader_bitmap"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_reader_close)>(
            asset_reader_symbol("_mine_host_asset_reader_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_READER_INVALID; return; }
        auto *out = outputPointer<mine_reader_bitmap>(cpu, s.x[3]);
        if (!out) { s.x[0] = MINE_READER_INVALID; return; }
        mine_reader_bitmap bitmap{};
        int result = call(session->owner.get(), uint32_t(s.x[1]), uint32_t(s.x[2]), &bitmap);
        MediaBytes owner{bitmap.pixels};
        if (!result) bitmap.pixels = reinterpret_cast<uint32_t *>(copyMediaBytes(cpu, bitmap.pixels, size_t(bitmap.width) * bitmap.height * sizeof(uint32_t)));
        *out = bitmap;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_reader_image_at", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_READER_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_reader_image_at)>(
            asset_reader_symbol("_mine_host_asset_reader_image_at"));
        auto *out = outputPointer<mine_reader_bitmap>(cpu, s.x[3]);
        if (!out) { s.x[0] = MINE_READER_INVALID; return; }
        mine_reader_bitmap bitmap{};
        int result = call(int(s.x[0]), int(s.x[1]), inputPointer<mine_reader_image_request>(cpu, s.x[2]), &bitmap, outputPointer<mine_reader_time>(cpu, s.x[4]));
        MediaBytes owner{bitmap.pixels};
        if (!result) bitmap.pixels = reinterpret_cast<uint32_t *>(copyMediaBytes(cpu, bitmap.pixels, size_t(bitmap.width) * bitmap.height * sizeof(uint32_t)));
        *out = bitmap;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_types", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_types)>(
            asset_export_symbol("_mine_host_asset_export_types"));
        s.x[0] = call(int(s.x[0]));
    });
}},
{"_mine_host_asset_export_aac_available", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_aac_available)>(
            asset_export_symbol("_mine_host_asset_export_aac_available"));
        s.x[0] = call();
    });
}},
{"_mine_host_asset_export_gpu_direct_frames", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_gpu_direct_frames)>(
            asset_export_symbol("_mine_host_asset_export_gpu_direct_frames"));
        s.x[0] = call();
    });
}},
{"_mine_host_asset_export_gpu_frames", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_gpu_frames)>(
            asset_export_symbol("_mine_host_asset_export_gpu_frames"));
        s.x[0] = call();
    });
}},
{"_mine_host_asset_export_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_open)>(
            asset_export_symbol("_mine_host_asset_export_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_close)>(
            asset_export_symbol("_mine_host_asset_export_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[4]);
        if (!token) { s.x[0] = MINE_EXPORT_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(int(s.x[0]), int(s.x[1]), uint32_t(s.x[2]), uint32_t(s.x[3]), &native);
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_step", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_step)>(
            asset_export_symbol("_mine_host_asset_export_step"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_close)>(
            asset_export_symbol("_mine_host_asset_export_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const int result = call(session->owner.get(), outputPointer<float>(cpu, s.x[1]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_close)>(
        asset_export_symbol("_mine_host_asset_export_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_asset_export_writer_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_open)>(
            asset_export_symbol("_mine_host_asset_export_writer_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[3]);
        if (!token) { s.x[0] = MINE_EXPORT_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(int(s.x[0]), uint32_t(s.x[1]), uint32_t(s.x[2]), &native);
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_fragment", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_fragment)>(
        asset_export_symbol("_mine_host_asset_export_writer_fragment"));
    static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
        asset_export_symbol("_mine_host_asset_export_writer_close"));
    auto *session = cpu.findAsset(s.x[0], close);
    s.x[0] = session ? call(session->owner.get(), int64_t(s.x[1]), int64_t(s.x[2])) : MINE_EXPORT_INVALID;
}},
{"_mine_host_asset_export_writer_video", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_video)>(
            asset_export_symbol("_mine_host_asset_export_writer_video"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_video video{};
        cpu.read(s.x[1], &video, sizeof(video));
        if (video.avcc_size) cpu.readable(reinterpret_cast<uintptr_t>(video.avcc), video.avcc_size);
        const int result = call(session->owner.get(), &video);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_video_codec", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_video_codec)>(
            asset_export_symbol("_mine_host_asset_export_writer_video_codec"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_video video{};
        cpu.read(s.x[1], &video, sizeof(video));
        if (video.avcc_size) cpu.readable(reinterpret_cast<uintptr_t>(video.avcc), video.avcc_size);
        s.x[0] = call(session->owner.get(), &video, uint32_t(s.x[2]));
    });
}},
{"_mine_host_asset_export_writer_video_color", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_video_color)>(
            asset_export_symbol("_mine_host_asset_export_writer_video_color"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_video video{};
        cpu.read(s.x[1], &video, sizeof(video));
        if (video.avcc_size) cpu.readable(reinterpret_cast<uintptr_t>(video.avcc), video.avcc_size);
        s.x[0] = call(session->owner.get(), &video, uint32_t(s.x[2]), uint32_t(s.x[3]));
    });
}},
{"_mine_host_asset_export_writer_video_hdr10", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_video_hdr10)>(
            asset_export_symbol("_mine_host_asset_export_writer_video_hdr10"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_video video{};
        cpu.read(s.x[1], &video, sizeof(video));
        if (video.avcc_size) cpu.readable(reinterpret_cast<uintptr_t>(video.avcc), video.avcc_size);
        auto *hdr = inputPointer<mine_hdr10_metadata>(cpu, s.x[4]);
        if (s.x[4] && !hdr) { s.x[0] = MINE_EXPORT_INVALID; return; }
        s.x[0] = call(session->owner.get(), &video, uint32_t(s.x[2]), uint32_t(s.x[3]), hdr);
    });
}},
{"_mine_host_asset_export_writer_prores", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_prores)>(
            asset_export_symbol("_mine_host_asset_export_writer_prores"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_video video{};
        cpu.read(s.x[1], &video, sizeof(video));
        if (video.avcc_size) { s.x[0] = MINE_EXPORT_INVALID; return; }
        s.x[0] = call(session->owner.get(), &video, uint32_t(s.x[2]), uint32_t(s.x[3]));
    });
}},
{"_mine_host_asset_export_writer_prores_frame", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_prores_frame)>(
            asset_export_symbol("_mine_host_asset_export_writer_prores_frame"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_prores_frame frame{};
        cpu.read(s.x[1], &frame, sizeof(frame));
        if (!frame.width || !frame.height || frame.width>16384 || frame.height>16384 ||
            frame.luma_stride>INT32_MAX || frame.chroma_stride>INT32_MAX) {
            s.x[0] = MINE_EXPORT_INVALID; return;
        }
        cpu.readable(reinterpret_cast<uintptr_t>(frame.luma), uint64_t(frame.luma_stride)*frame.height);
        cpu.readable(reinterpret_cast<uintptr_t>(frame.chroma), uint64_t(frame.chroma_stride)*frame.height);
        s.x[0] = call(session->owner.get(), &frame);
    });
}},
{"_mine_host_asset_export_writer_prores_frame_for_format", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_prores_frame_for_format)>(
            asset_export_symbol("_mine_host_asset_export_writer_prores_frame_for_format"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        mine_asset_writer_prores_frame frame{};
        cpu.read(s.x[1], &frame, sizeof(frame));
        const uint32_t format=uint32_t(s.x[2]);
        if (!frame.width || !frame.height || frame.width>16384 || frame.height>16384 ||
            !frame.luma || frame.luma_stride>INT32_MAX || frame.chroma_stride>INT32_MAX) {
            s.x[0] = MINE_EXPORT_INVALID; return;
        }
        cpu.readable(reinterpret_cast<uintptr_t>(frame.luma), uint64_t(frame.luma_stride)*frame.height);
        if (format==MINE_VIDEO_P210_VIDEO_RANGE && frame.chroma)
            cpu.readable(reinterpret_cast<uintptr_t>(frame.chroma), uint64_t(frame.chroma_stride)*frame.height);
        s.x[0] = call(session->owner.get(), &frame,format);
    });
}},
{"_mine_host_asset_export_writer_audio", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_audio)>(
            asset_export_symbol("_mine_host_asset_export_writer_audio"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const int result = call(session->owner.get(), uint32_t(s.x[1]), uint32_t(s.x[2]), uint32_t(s.x[3]));
        if (!result) session->channels = uint32_t(s.x[2]);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_aac", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_aac)>(
            asset_export_symbol("_mine_host_asset_export_writer_aac"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const int result = call(session->owner.get(), uint32_t(s.x[1]), uint32_t(s.x[2]), uint32_t(s.x[3]), uint32_t(s.x[4]));
        if (!result) session->channels = uint32_t(s.x[2]);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_pcm", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_pcm)>(
            asset_export_symbol("_mine_host_asset_export_writer_pcm"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const uint32_t frames = uint32_t(s.x[2]);
        const uint32_t format = uint32_t(MINE_EXPORT_PCM_S16LE);
        if (!session->channels || (format != MINE_EXPORT_PCM_S16LE && format != MINE_EXPORT_PCM_F32LE)) {
            s.x[0] = MINE_EXPORT_INVALID; return;
        }
        const size_t bytes = size_t(frames) * session->channels * (format == MINE_EXPORT_PCM_S16LE ? 2 : 4);
        const auto *data = bytes ? static_cast<const uint8_t *>(cpu.readable(s.x[1], bytes)) : nullptr;
        const int result = call(session->owner.get(), data, frames, int64_t(s.x[3]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_pcm_interleaved", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_pcm_interleaved)>(
            asset_export_symbol("_mine_host_asset_export_writer_pcm_interleaved"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const uint32_t frames = uint32_t(s.x[2]);
        const uint32_t format = uint32_t(s.x[4]);
        if (!session->channels || (format != MINE_EXPORT_PCM_S16LE && format != MINE_EXPORT_PCM_F32LE)) {
            s.x[0] = MINE_EXPORT_INVALID; return;
        }
        const size_t bytes = size_t(frames) * session->channels * (format == MINE_EXPORT_PCM_S16LE ? 2 : 4);
        const auto *data = bytes ? static_cast<const uint8_t *>(cpu.readable(s.x[1], bytes)) : nullptr;
        const int result = call(session->owner.get(), data, frames, int64_t(s.x[3]), format);
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_text_metadata", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_text_metadata)>(
            asset_export_symbol("_mine_host_asset_export_writer_text_metadata"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const int result = call(session->owner.get(), optionalString(cpu, s.x[1]), optionalString(cpu, s.x[2]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_text_track", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_text_track)>(
            asset_export_symbol("_mine_host_asset_export_writer_text_track"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const int result = call(session->owner.get(), uint32_t(s.x[1]), uint32_t(s.x[2]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_text_sample", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_text_sample)>(
            asset_export_symbol("_mine_host_asset_export_writer_text_sample"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const auto size = uint32_t(s.x[2]);
        const auto *data = size ? static_cast<const uint8_t *>(cpu.readable(s.x[1], size)) : nullptr;
        const int result = call(session->owner.get(), data, size, int64_t(s.x[3]), int64_t(s.x[4]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_metadata_track", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_metadata_track)>(
            asset_export_symbol("_mine_host_asset_export_writer_metadata_track"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        const auto size = uint32_t(s.x[4]);
        const auto *description = size ? static_cast<const uint8_t *>(cpu.readable(s.x[3], size)) : nullptr;
        s.x[0] = session ? call(session->owner.get(), uint32_t(s.x[1]), uint32_t(s.x[2]), description, size) : MINE_EXPORT_INVALID;
    });
}},
{"_mine_host_asset_export_writer_metadata_sample", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_metadata_sample)>(
            asset_export_symbol("_mine_host_asset_export_writer_metadata_sample"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        const auto size = uint32_t(s.x[2]);
        const auto *data = size ? static_cast<const uint8_t *>(cpu.readable(s.x[1], size)) : nullptr;
        s.x[0] = session ? call(session->owner.get(), data, size, int64_t(s.x[3]), int64_t(s.x[4])) : MINE_EXPORT_INVALID;
    });
}},
{"_mine_host_asset_export_writer_append", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_append)>(
            asset_export_symbol("_mine_host_asset_export_writer_append"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const auto size = s.x[2];
        const auto *data = size ? static_cast<const uint8_t *>(cpu.readable(s.x[1], size)) : nullptr;
        const int result = call(session->owner.get(), data, size, int64_t(s.x[3]), int64_t(s.x[4]), int64_t(s.x[5]), uint32_t(s.x[6]));
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_finish", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_finish)>(
            asset_export_symbol("_mine_host_asset_export_writer_finish"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
            asset_export_symbol("_mine_host_asset_export_writer_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_EXPORT_INVALID; return; }
        const int result = call(session->owner.get());
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_writer_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_writer_close)>(
        asset_export_symbol("_mine_host_asset_export_writer_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_ycbcr_to_bgra", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        mine_ycbcr_frame frame{};
        cpu.read(s.x[0], &frame, sizeof(frame));
        size_t planes[3], output;
        if (!mine_ycbcr_frame_spans(&frame, planes, &output)) { s.x[0] = 0; return; }
        const auto *luma = static_cast<const uint8_t *>(cpu.readable(s.x[1], planes[0]));
        const auto *chroma = planes[1] ? static_cast<const uint8_t *>(cpu.readable(s.x[2], planes[1])) : nullptr;
        const auto *redChroma = planes[2] ? static_cast<const uint8_t *>(cpu.readable(s.x[3], planes[2])) : nullptr;
        auto *destination = static_cast<uint8_t *>(cpu.writable(s.x[4], output));
        s.x[0] = mine_host_ycbcr_to_bgra(&frame, luma, chroma, redChroma, destination);
    });
}},
{"_mine_host_asset_export_bgra_nv12", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_EXPORT_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_bgra_nv12)>(
            asset_export_symbol("_mine_host_asset_export_bgra_nv12"));
        const uint32_t width = uint32_t(s.x[6]), height = uint32_t(s.x[7]);
        const auto inputStride = uint32_t(s.x[1]), yStride = uint32_t(s.x[3]), uvStride = uint32_t(s.x[5]);
        const auto *input = static_cast<const uint8_t *>(cpu.readable(s.x[0], size_t(inputStride) * height));
        auto *y = static_cast<uint8_t *>(cpu.writable(s.x[2], size_t(yStride) * height));
        auto *uv = static_cast<uint8_t *>(cpu.writable(s.x[4], size_t(uvStride) * (height / 2)));
        s.x[0] = call(input, inputStride, y, yStride, uv, uvStride, width, height);
    });
}},
{"_mine_host_asset_export_gpu_region", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_DECODE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_gpu_region)>(
            asset_export_symbol("_mine_host_asset_export_gpu_region"));
        static const auto close = reinterpret_cast<decltype(&mine_host_asset_export_gpu_close)>(
            asset_export_symbol("_mine_host_asset_export_gpu_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[0]);
        auto *out = outputPointer<mine_decode_image>(cpu, s.x[4]);
        if (!token || !out) { s.x[0] = MINE_DECODE_INVALID; return; }
        auto *session = cpu.findAsset(*token, close);
        if (*token && !session) { s.x[0] = MINE_DECODE_INVALID; return; }
        void *native = session ? session->owner.get() : nullptr;
        mine_decode_image image{};
        int result = call(&native, uint32_t(s.x[1]), uint32_t(s.x[2]), inputPointer<mine_asset_video_region>(cpu, s.x[3]), &image);
        if (!session && native) *token = cpu.storeAsset(native, close);
        if (!result) cpu.mapDecodePlanes(image, false);
        *out = image;
        s.x[0] = result;
    });
}},
{"_mine_host_asset_export_gpu_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_asset_export_gpu_close)>(
        asset_export_symbol("_mine_host_asset_export_gpu_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_capture_audio_info", [](Cpu &cpu,State &s){
    marshal(cpu,s,MINE_CAPTURE_INVALID,[&]{
        static const auto call=reinterpret_cast<decltype(&mine_host_capture_audio_info)>(capture_symbol("_mine_host_capture_audio_info"));
        auto *format=outputPointer<mine_capture_audio_format>(cpu,s.x[1]);if(!format){s.x[0]=MINE_CAPTURE_INVALID;return;}
        std::string identifier(optionalString(cpu,s.x[0])?:"");mine_capture_audio_format native{};
        auto work=[&]{return call(identifier.c_str(),&native);};int result=loaderDepth?work():cpu.withoutExecutionLock(work);
        cpu.write(s.x[1],&native,sizeof(native));s.x[0]=result;
    });
}},
{"_mine_host_capture_audio_open", [](Cpu &cpu,State &s){
    marshal(cpu,s,MINE_CAPTURE_INVALID,[&]{
        static const auto call=reinterpret_cast<decltype(&mine_host_capture_audio_open)>(capture_symbol("_mine_host_capture_audio_open"));
        static const auto close=reinterpret_cast<decltype(&mine_host_capture_audio_close)>(capture_symbol("_mine_host_capture_audio_close"));
        auto *token=outputPointer<uint64_t>(cpu,s.x[2]);const auto *format=inputPointer<mine_capture_audio_format>(cpu,s.x[1]);if(!token||!format){s.x[0]=MINE_CAPTURE_INVALID;return;}*token=0;
        std::string identifier(optionalString(cpu,s.x[0])?:"");auto requested=*format;void *native=nullptr;
        auto work=[&]{return call(identifier.c_str(),&requested,&native);};int result=loaderDepth?work():cpu.withoutExecutionLock(work);
        if(!result){uint64_t value=cpu.storeAsset(native,close);try{cpu.write(s.x[2],&value,sizeof(value));}catch(...){cpu.closeAsset(value,close);throw;}}s.x[0]=result;
    });
}},
{"_mine_host_capture_audio_read", [](Cpu &cpu,State &s){
    marshal(cpu,s,MINE_CAPTURE_INVALID,[&]{
        static const auto call=reinterpret_cast<decltype(&mine_host_capture_audio_read)>(capture_symbol("_mine_host_capture_audio_read"));
        static const auto close=reinterpret_cast<decltype(&mine_host_capture_audio_close)>(capture_symbol("_mine_host_capture_audio_close"));
        auto *session=cpu.findAsset(s.x[0],close);uint32_t capacity=uint32_t(s.x[2]),timeout=uint32_t(s.x[3]);
        if(!session||!capacity||capacity>1048576||!outputPointer<mine_capture_audio_packet>(cpu,s.x[4])){s.x[0]=MINE_CAPTURE_INVALID;return;}
        cpu.writable(s.x[1],capacity);std::vector<uint8_t> bytes(capacity);mine_capture_audio_packet packet{};auto owner=session->owner;
        auto work=[&]{return call(owner.get(),bytes.data(),capacity,timeout,&packet);};int result=loaderDepth?work():cpu.withoutExecutionLock(work);
        if(!result)cpu.write(s.x[1],bytes.data(),packet.bytes);cpu.write(s.x[4],&packet,sizeof(packet));s.x[0]=result;
    });
}},
{"_mine_host_capture_audio_stop", [](Cpu &cpu,State &s){
    static const auto call=reinterpret_cast<decltype(&mine_host_capture_audio_stop)>(capture_symbol("_mine_host_capture_audio_stop"));
    static const auto close=reinterpret_cast<decltype(&mine_host_capture_audio_close)>(capture_symbol("_mine_host_capture_audio_close"));
    if(auto *session=cpu.findAsset(s.x[0],close))call(session->owner.get());
}},
{"_mine_host_capture_audio_close", [](Cpu &cpu,State &s){
    static const auto close=reinterpret_cast<decltype(&mine_host_capture_audio_close)>(capture_symbol("_mine_host_capture_audio_close"));cpu.closeAsset(s.x[0],close);
}},

{"_mine_host_capture_authorization", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_authorization)>(
            capture_symbol("_mine_host_capture_authorization"));
        s.x[0] = call(int32_t(s.x[0]));
    });
}},
{"_mine_host_arm64_capture_devices", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        using Enumerate = void (*)(int, mine_capture_visitor, void *);
        static const auto enumerate = reinterpret_cast<Enumerate>(capture_symbol("_mine_host_capture_devices"));
        if (!s.x[1]) return;
        using Devices = std::vector<std::pair<std::string, std::string>>;
        Devices devices;
        enumerate(int(s.x[0]), [](void *opaque, const char *identifier, const char *name) {
            static_cast<Devices *>(opaque)->emplace_back(identifier, name);
        }, &devices);
        const uint64_t visitor = s.x[1], context = s.x[2];
        for (const auto &[id, name] : devices) {
            SocketGuestAllocations strings{cpu, {}};
            const uint64_t args[] = {context, strings.copy(id.c_str(), id.size()+1),
                                     strings.copy(name.c_str(), name.size()+1)};
            cpu.call(visitor, args);
        }
    });
}},
{"_mine_host_capture_video_formats", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_formats)>(
            capture_symbol("_mine_host_capture_video_formats"));
        const uint64_t visitor = s.x[1], context = s.x[2];
        if (!visitor) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        std::vector<mine_capture_video_format> formats;
        int result = call(optionalString(cpu, s.x[0]), [](void *opaque, const mine_capture_video_format *value) {
            static_cast<std::vector<mine_capture_video_format> *>(opaque)->push_back(*value);
        }, &formats);
        if (!result && !formats.empty()) {
            SocketGuestAllocations storage{cpu, {}};
            uint64_t address = storage.copy(&formats.front(), sizeof(formats.front()));
            for (const auto &format : formats) {
                cpu.write(address, &format, sizeof(format));
                const uint64_t args[] = {context, address};
                cpu.call(visitor, args);
            }
        }
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_open)>(
            capture_symbol("_mine_host_capture_video_open"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_close)>(
            capture_symbol("_mine_host_capture_video_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[1]);
        if (!token) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(optionalString(cpu, s.x[0]), &native, outputPointer<mine_capture_video_format>(cpu, s.x[2]));
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_lock", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_lock)>(
            capture_symbol("_mine_host_capture_video_lock"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_close)>(
            capture_symbol("_mine_host_capture_video_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[1]);
        if (!token) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(optionalString(cpu, s.x[0]), &native);
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_current", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_current)>(
            capture_symbol("_mine_host_capture_video_current"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_close)>(
            capture_symbol("_mine_host_capture_video_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        const int result = call(session->owner.get(), outputPointer<mine_capture_video_format>(cpu, s.x[1]));
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_set_format", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_set_format)>(
            capture_symbol("_mine_host_capture_video_set_format"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_close)>(
            capture_symbol("_mine_host_capture_video_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        const int result = call(session->owner.get(), inputPointer<mine_capture_video_format>(cpu, s.x[1]));
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_set_duration", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_set_duration)>(
            capture_symbol("_mine_host_capture_video_set_duration"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_close)>(
            capture_symbol("_mine_host_capture_video_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        const int result = call(session->owner.get(), uint32_t(s.x[1]), uint32_t(s.x[2]));
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_close)>(
        capture_symbol("_mine_host_capture_video_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_capture_video_stream_probe", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_stream_probe)>(
            capture_symbol("_mine_host_capture_video_stream_probe"));
        s.x[0] = call(optionalString(cpu, s.x[0]), outputPointer<mine_capture_video_format>(cpu, s.x[1]));
    });
}},
{"_mine_host_capture_video_stream_start", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_stream_start)>(
            capture_symbol("_mine_host_capture_video_stream_start"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_stream_close)>(
            capture_symbol("_mine_host_capture_video_stream_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[1]);
        auto *format = outputPointer<mine_capture_video_format>(cpu, s.x[2]);
        if (!token || !format) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        int result = call(optionalString(cpu, s.x[0]), &native, format);
        if (!result) *token = cpu.storeAsset(native, close);
        s.x[0] = result;
    });
}},
{"_mine_host_capture_video_stream_read", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_video_stream_close)>(
            capture_symbol("_mine_host_capture_video_stream_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        const uint64_t address=s.x[1], capacity=s.x[3], ptsAddress=s.x[4];
        const uint32_t stride=uint32_t(s.x[2]);
        if (!session || !outputPointer<int64_t>(cpu,ptsAddress)) { s.x[0]=MINE_CAPTURE_INVALID; return; }
        if (address) cpu.writable(address,capacity);
        auto owner=session->owner;
        auto wait=[&] { return waitCaptureVideoStream(owner.get(),address!=0,stride,capacity); };
        int result=loaderDepth ? wait() : cpu.withoutExecutionLock(wait);
        int64_t pts=0;
        if (!result) {
            // The guest can change its memory map while the camera fd is idle.
            void *buffer=address ? cpu.writable(address,capacity) : nullptr;
            result=dequeueCaptureVideoStream(owner.get(),buffer,stride,capacity,&pts);
        }
        cpu.write(ptsAddress,&pts,sizeof(pts));
        s.x[0]=result;
    });
}},
{"_mine_host_capture_video_stream_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_capture_video_stream_close)>(
        capture_symbol("_mine_host_capture_video_stream_close"));
    cpu.closeAsset(s.x[0], call);
}},
{"_mine_host_capture_screen_available", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_available)>(
            capture_symbol("_mine_host_capture_screen_available"));
        s.x[0] = call(outputPointer<uint32_t>(cpu, s.x[0]));
    });
}},
{"_mine_host_capture_screen_create", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_create)>(
            capture_symbol("_mine_host_capture_screen_create"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
            capture_symbol("_mine_host_capture_screen_close"));
        auto *token = outputPointer<uint64_t>(cpu, s.x[0]);
        if (!token) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        *token = 0;
        void *native = nullptr;
        const int result = call(&native);
        if (!result) {
            *token = cpu.storeAsset(native, close);
        }
        s.x[0] = result;
    });
}},
{"_mine_host_capture_screen_start", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_start)>(
            capture_symbol("_mine_host_capture_screen_start"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
            capture_symbol("_mine_host_capture_screen_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        mine_screen_request request{};
        uint32_t size = 0;
        cpu.read(s.x[1], &size, sizeof(size));
        if (size != MINE_SCREEN_REQUEST_BASE_SIZE && size != sizeof(request)) {
            s.x[0] = MINE_CAPTURE_INVALID;
            return;
        }
        cpu.read(s.x[1], &request, size);
        auto owner = session->owner;
        auto perform = [&] { return call(owner.get(), &request); };
        const int result = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
        s.x[0] = result;
    });
}},
{"_mine_host_capture_screen_next", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_next)>(
            capture_symbol("_mine_host_capture_screen_next"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
            capture_symbol("_mine_host_capture_screen_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        if (!outputPointer<mine_screen_frame>(cpu, s.x[2])) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        mine_screen_frame frame{};
        auto owner = session->owner;
        auto perform = [&] { return call(owner.get(), uint32_t(s.x[1]), &frame); };
        const int result = loaderDepth ? perform() : cpu.withoutExecutionLock(perform);
        if (!result && frame.planes[0].data) {
            try {
                cpu.mapVideoBuffers(cpu.process_.screenPlanes, frame.token, {frame.planes[0].data, nullptr},
                                    {size_t(frame.planes[0].size), 0}, Read);
            } catch (...) {
                static const auto release = reinterpret_cast<decltype(&mine_host_capture_screen_frame_release)>(
                    capture_symbol("_mine_host_capture_screen_frame_release"));
                release(frame.token);
                throw;
            }
        }
        cpu.write(s.x[2], &frame, sizeof(frame));
        s.x[0] = result;
    });
}},
{"_mine_host_capture_screen_frame_copy", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_frame_copy)>(
            capture_symbol("_mine_host_capture_screen_frame_copy"));
        auto planes = outputPlanes<mine_screen_destination>(cpu, s.x[1]);
        s.x[0] = call(s.x[0], planes.data());
    });
}},
{"_mine_host_capture_screen_frame_image", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_frame_image)>(
            capture_symbol("_mine_host_capture_screen_frame_image"));
        auto *out = outputPointer<mine_decode_image>(cpu, s.x[1]);
        if (!out) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        mine_decode_image image{};
        int result = call(s.x[0], &image);
        if (!result) cpu.mapDecodePlanes(image, false);
        *out = image;
        s.x[0] = result;
    });
}},
{"_mine_host_capture_screen_frame_release", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_frame_release)>(
            capture_symbol("_mine_host_capture_screen_frame_release"));
        cpu.unmapVideoBuffers(cpu.process_.screenPlanes, s.x[0]);
        call(s.x[0]);
    });
}},
{"_mine_host_capture_screen_stop", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_stop)>(
            capture_symbol("_mine_host_capture_screen_stop"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
            capture_symbol("_mine_host_capture_screen_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (session) call(session->owner.get());
    });
}},
{"_mine_host_capture_screen_stats", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_stats)>(
            capture_symbol("_mine_host_capture_screen_stats"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
            capture_symbol("_mine_host_capture_screen_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        if (!session) { s.x[0] = MINE_CAPTURE_INVALID; return; }
        const int result = call(session->owner.get(), outputPointer<mine_screen_stats>(cpu, s.x[1]));
        s.x[0] = result;
    });
}},
{"_mine_host_capture_screen_gpu_stats", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_gpu_stats)>(
            capture_symbol("_mine_host_capture_screen_gpu_stats"));
        const uint32_t count = uint32_t(s.x[1]);
        auto *values = s.x[0] && count ? static_cast<uint64_t *>(cpu.writable(s.x[0], size_t(count) * sizeof(uint64_t))) : nullptr;
        call(values, count);
    });
}},
{"_mine_host_capture_screen_error", [](Cpu &cpu, State &s) {
    marshal(cpu, s, MINE_CAPTURE_INVALID, [&] {
        static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_error)>(
            capture_symbol("_mine_host_capture_screen_error"));
        static const auto close = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
            capture_symbol("_mine_host_capture_screen_close"));
        auto *session = cpu.findAsset(s.x[0], close);
        const size_t size = s.x[2];
        char *bytes = s.x[1] && size ? static_cast<char *>(cpu.writable(s.x[1], size)) : nullptr;
        s.x[0] = session ? call(session->owner.get(), bytes, size) : 0;
    });
}},
{"_mine_host_capture_screen_close", [](Cpu &cpu, State &s) {
    static const auto call = reinterpret_cast<decltype(&mine_host_capture_screen_close)>(
        capture_symbol("_mine_host_capture_screen_close"));
    cpu.closeAsset(s.x[0], call);
}},
