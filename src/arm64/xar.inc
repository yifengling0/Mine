// SPDX-License-Identifier: MIT
// File and subdocument handles borrow the archive tree; iterators carry an
// independent lifetime and must stop traversing when that tree is closed.
{"_mine_host_xar_open", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto open = reinterpret_cast<decltype(&xar_open)>(xar_symbol("_mine_host_xar_open"));
        auto archive = open(cpu.cString(s.x[0]).data(), int32_t(s.x[1]));
        if (!archive) { s.x[0] = 0; return; }
        std::shared_ptr<const void> owner(archive, XarCloser{});
        uint64_t token = cpu.process_.nextHostHandle++;
        cpu.process_.xarArchives.emplace(token, std::move(owner)); s.x[0] = token;
    });
}},
{"_mine_host_xar_close", [](Cpu &cpu, State &s) {
    const uint64_t token = s.x[0];
    if (!cpu.process_.xarArchives.contains(token)) { s.x[0] = uint64_t(-1); return; }
    std::erase_if(cpu.process_.xarEntries, [token](const auto &p) { return p.second.archive == token; });
    for (auto &[id, it] : cpu.process_.xarIterators) if (it.archive == token) it.archive = 0;
    // Explicit close can report write errors; the process destructor uses the
    // same owner to close archives that the guest leaves open.
    auto it = cpu.process_.xarArchives.find(token);
    auto &status = std::get_deleter<XarCloser>(it->second)->status;
    int value = -1; status = &value;
    cpu.process_.xarArchives.erase(it); s.x[0] = uint64_t(int64_t(value));
}},
{"_mine_host_xar_iter_new", [](Cpu &cpu, State &s) {
    static const auto create = reinterpret_cast<decltype(&xar_iter_new)>(xar_symbol("_mine_host_xar_iter_new"));
    static const auto release = reinterpret_cast<decltype(&xar_iter_free)>(xar_symbol("_mine_host_xar_iter_free"));
    xar_iter_t ptr = create();
    if (!ptr) { s.x[0] = 0; return; }
    std::shared_ptr<const void> owner(ptr, [](const void *p) { release(static_cast<xar_iter_t>(p)); });
    auto token = cpu.process_.nextHostHandle++;
    cpu.process_.xarIterators.emplace(token, XarIterator{std::move(owner), 0}); s.x[0] = token;
}},
{"_mine_host_xar_iter_free", [](Cpu &cpu, State &s) { cpu.process_.xarIterators.erase(s.x[0]); }},
{"_mine_host_xar_file_first", [](Cpu &cpu, State &s) {
    static const auto first = reinterpret_cast<decltype(&xar_file_first)>(xar_symbol("_mine_host_xar_file_first"));
    auto archive = cpu.process_.xarArchives.find(s.x[0]);
    auto it = cpu.process_.xarIterators.find(s.x[1]);
    if (archive == cpu.process_.xarArchives.end() || it == cpu.process_.xarIterators.end()) { s.x[0] = 0; return; }
    const auto file = first(static_cast<xar_t>(archive->second.get()), static_cast<xar_iter_t>(it->second.owner.get()));
    it->second.archive = file ? archive->first : 0;
    s.x[0] = cpu.xarEntry(file, archive->first, false);
}},
{"_mine_host_xar_file_next", [](Cpu &cpu, State &s) {
    static const auto next = reinterpret_cast<decltype(&xar_file_next)>(xar_symbol("_mine_host_xar_file_next"));
    auto it = cpu.process_.xarIterators.find(s.x[0]);
    if (it == cpu.process_.xarIterators.end() || !it->second.archive) { s.x[0] = 0; return; }
    auto file = next(static_cast<xar_iter_t>(it->second.owner.get()));
    s.x[0] = cpu.xarEntry(file, it->second.archive, false);
    if (!file) it->second.archive = 0;
}},
{"_mine_host_xar_subdoc_first", [](Cpu &cpu, State &s) {
    static const auto first = reinterpret_cast<decltype(&xar_subdoc_first)>(xar_symbol("_mine_host_xar_subdoc_first"));
    auto archive = cpu.process_.xarArchives.find(s.x[0]);
    s.x[0] = archive == cpu.process_.xarArchives.end() ? 0 : cpu.xarEntry(first(static_cast<xar_t>(archive->second.get())),archive->first,true);
}},
{"_mine_host_xar_subdoc_next", [](Cpu &cpu, State &s) {
    static const auto next = reinterpret_cast<decltype(&xar_subdoc_next)>(xar_symbol("_mine_host_xar_subdoc_next"));
    auto *entry = cpu.findXarEntry(s.x[0],true);
    s.x[0] = entry ? cpu.xarEntry(next(static_cast<xar_subdoc_t>(entry->native)),entry->archive,true) : 0;
}},
{"_mine_host_xar_get_path", [](Cpu &cpu, State &s) {
    static const auto path = reinterpret_cast<decltype(&xar_get_path)>(xar_symbol("_mine_host_xar_get_path"));
    auto *entry = cpu.findXarEntry(s.x[0],false);
    MediaBytes name{entry ? path(static_cast<xar_file_t>(entry->native)) : nullptr};
    s.x[0] = name.value ? copyMediaBytes(cpu,name.value,std::strlen(static_cast<const char *>(name.value))+1) : 0;
}},
{"_mine_host_xar_subdoc_name", [](Cpu &cpu, State &s) {
    static const auto name = reinterpret_cast<decltype(&xar_subdoc_name)>(xar_symbol("_mine_host_xar_subdoc_name"));
    auto *entry = cpu.findXarEntry(s.x[0],true);
    auto text = entry ? name(static_cast<xar_subdoc_t>(entry->native)) : nullptr;
    s.x[0] = text ? cpu.internImageString(text) : 0;
}},
{"_mine_host_xar_extract_tofile", [](Cpu &cpu, State &s) {
    marshal(cpu,s,-1,[&] {
        static const auto extract = reinterpret_cast<decltype(&xar_extract_tofile)>(xar_symbol("_mine_host_xar_extract_tofile"));
        auto archive = cpu.process_.xarArchives.find(s.x[0]); auto *file = cpu.findXarEntry(s.x[1],false);
        if (!file || archive == cpu.process_.xarArchives.end() || file->archive != archive->first) { s.x[0] = uint64_t(-1); return; }
        s.x[0] = extract(static_cast<xar_t>(archive->second.get()),static_cast<xar_file_t>(file->native),cpu.cString(s.x[2]).data());
    });
}},
{"_mine_host_xar_prop_get", [](Cpu &cpu, State &s) { cpu.xarProperty(s,false); }},
{"_mine_host_xar_subdoc_prop_get", [](Cpu &cpu, State &s) { cpu.xarProperty(s,true); }},
{"_mine_host_xar_add_frombuffer", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto add = reinterpret_cast<decltype(&xar_add_frombuffer)>(
            xar_symbol("_mine_host_xar_add_frombuffer"));
        const auto archive = cpu.process_.xarArchives.find(s.x[0]);
        auto *parent = cpu.findXarEntry(s.x[1], false);
        if (archive == cpu.process_.xarArchives.end() ||
            (s.x[1] && (!parent || parent->archive != archive->first)) || (!s.x[3] && s.x[4])) {
            s.x[0] = 0;
            return;
        }
        char empty = 0;
        auto *buffer = s.x[4] ? const_cast<char *>(static_cast<const char *>(cpu.readable(s.x[3], s.x[4]))) : &empty;
        auto file = add(static_cast<xar_t>(archive->second.get()),
                        parent ? static_cast<xar_file_t>(parent->native) : nullptr,
                        cpu.cString(s.x[2]).data(), buffer, s.x[4]);
        s.x[0] = cpu.xarEntry(file, archive->first, false);
    });
}},
{"_mine_host_xar_add_frompath", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto add = reinterpret_cast<decltype(&xar_add_frompath)>(
            xar_symbol("_mine_host_xar_add_frompath"));
        const auto archive = cpu.process_.xarArchives.find(s.x[0]);
        auto *parent = cpu.findXarEntry(s.x[1], false);
        if (archive == cpu.process_.xarArchives.end() ||
            (s.x[1] && (!parent || parent->archive != archive->first))) {
            s.x[0] = 0;
            return;
        }
        auto file = add(static_cast<xar_t>(archive->second.get()),
                        parent ? static_cast<xar_file_t>(parent->native) : nullptr,
                        cpu.cString(s.x[2]).data(), cpu.cString(s.x[3]).data());
        s.x[0] = cpu.xarEntry(file, archive->first, false);
    });
}},
{"_mine_host_xar_opt_set", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        static const auto set = reinterpret_cast<decltype(&xar_opt_set)>(xar_symbol("_mine_host_xar_opt_set"));
        const auto archive = cpu.process_.xarArchives.find(s.x[0]);
        s.x[0] = archive == cpu.process_.xarArchives.end() ? -1 :
            set(static_cast<xar_t>(archive->second.get()), cpu.cString(s.x[1]).data(),
                cpu.cString(s.x[2]).data());
    });
}},
{"_mine_host_xar_prop_set", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        static const auto set = reinterpret_cast<decltype(&xar_prop_set)>(xar_symbol("_mine_host_xar_prop_set"));
        auto *entry = cpu.findXarEntry(s.x[0], false);
        s.x[0] = entry ? set(static_cast<xar_file_t>(entry->native), cpu.cString(s.x[1]).data(),
                            optionalString(cpu, s.x[2])) : -1;
    });
}},
{"_mine_host_xar_subdoc_new", [](Cpu &cpu, State &s) {
    marshal(cpu, s, 0, [&] {
        static const auto create = reinterpret_cast<decltype(&xar_subdoc_new)>(
            xar_symbol("_mine_host_xar_subdoc_new"));
        const auto archive = cpu.process_.xarArchives.find(s.x[0]);
        if (archive == cpu.process_.xarArchives.end()) { s.x[0] = 0; return; }
        auto entry = create(static_cast<xar_t>(archive->second.get()), cpu.cString(s.x[1]).data());
        s.x[0] = cpu.xarEntry(entry, archive->first, true);
    });
}},
{"_mine_host_xar_subdoc_prop_set", [](Cpu &cpu, State &s) {
    marshal(cpu, s, -1, [&] {
        static const auto set = reinterpret_cast<decltype(&xar_subdoc_prop_set)>(
            xar_symbol("_mine_host_xar_subdoc_prop_set"));
        auto *entry = cpu.findXarEntry(s.x[0], true);
        s.x[0] = entry ? set(static_cast<xar_subdoc_t>(entry->native), cpu.cString(s.x[1]).data(),
                            optionalString(cpu, s.x[2])) : -1;
    });
}},
