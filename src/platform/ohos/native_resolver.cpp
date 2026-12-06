// SPDX-License-Identifier: MIT
#include "bridge/darwin_errno.hpp"
#include "../../../sdk/include/mine/resolver_abi.h"
#include "../../../sdk/include/mine/network_state_abi.h"
#include "../../../sdk/include/mine/wifi_abi.h"
#include <arpa/inet.h>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <ifaddrs.h>
#include <net/if.h>
#include <network/netmanager/net_connection.h>
#include <sstream>
#include <string>

namespace mine::ohos {
namespace {
int networkError(int error) {
    guest_errno = darwin_errno(error);
    return -1;
}
bool defaultNetwork(NetConn_NetHandle &network, NetConn_ConnectionProperties &properties) {
    return !OH_NetConn_GetDefaultNet(&network) && !OH_NetConn_GetConnectionProperties(&network, &properties);
}
bool ipv4Route(const NetConn_Route &route) {
    in_addr destination{};
    return route.isDefaultRoute && inet_pton(AF_INET, route.destination.address, &destination) == 1;
}
bool hasResolvConfNameserver() {
    std::ifstream config("/etc/resolv.conf");
    std::string line;
    while (std::getline(config, line)) {
        std::istringstream fields(line);
        std::string key, address;
        if (!(fields >> key >> address) || key != "nameserver") continue;
        in_addr a4{};
        in6_addr a6{};
        if (inet_pton(AF_INET, address.c_str(), &a4) == 1 || inet_pton(AF_INET6, address.c_str(), &a6) == 1)
            return true;
    }
    return false;
}
bool fallbackUpInterface(mine_network_interface &outEntry, uint32_t &capabilities) {
    ifaddrs *list = nullptr;
    if (getifaddrs(&list) != 0 || !list) return false;
    bool found = false;
    for (ifaddrs *a = list; a; a = a->ifa_next) {
        if (!a->ifa_name || !a->ifa_addr || (a->ifa_flags & IFF_LOOPBACK) ||
            !(a->ifa_flags & IFF_UP) || !(a->ifa_flags & IFF_RUNNING))
            continue;
        if (a->ifa_addr->sa_family == AF_INET) {
            auto addr = reinterpret_cast<sockaddr_in *>(a->ifa_addr)->sin_addr.s_addr;
            if (addr == INADDR_ANY) continue;
            capabilities |= MINE_NETWORK_IPV4;
        } else if (a->ifa_addr->sa_family == AF_INET6) {
            auto addr = reinterpret_cast<sockaddr_in6 *>(a->ifa_addr)->sin6_addr;
            if (IN6_IS_ADDR_UNSPECIFIED(&addr)) continue;
            capabilities |= MINE_NETWORK_IPV6;
        } else {
            continue;
        }
        if (!found) {
            const size_t len = strnlen(a->ifa_name, sizeof(outEntry.name));
            if (len && len < sizeof(outEntry.name)) {
                outEntry = {};
                outEntry.index = if_nametoindex(a->ifa_name);
                outEntry.type = (strncmp(a->ifa_name, "wl", 2) == 0) ? MINE_NETWORK_TYPE_WIFI : MINE_NETWORK_TYPE_WIRED;
                std::memcpy(outEntry.name, a->ifa_name, len);
                found = outEntry.index != 0;
            }
        }
    }
    freeifaddrs(list);
    return found;
}
}
int nativeNetworkPrimaryIPv4(mine_primary_ipv4 *out) {
    if (!out) return networkError(EFAULT);
    NetConn_NetHandle network{};
    NetConn_ConnectionProperties properties{};
    if (defaultNetwork(network, properties)) {
        for (int i = 0; i < properties.routeListSize && i < NETCONN_MAX_ROUTE_SIZE; ++i) {
            const auto &route = properties.routeList[i];
            if (!ipv4Route(route)) continue;
            const char *interfaceName = route.iface[0] ? route.iface : properties.ifaceName;
            const size_t length = strnlen(interfaceName, sizeof(out->interface_name));
            if (!length || length >= sizeof(out->interface_name)) return networkError(ENAMETOOLONG);
            mine_primary_ipv4 value{};
            std::memcpy(value.interface_name, interfaceName, length);
            if (route.hasGateway && inet_pton(AF_INET, route.gateway.address, &value.gateway_network_order) == 1)
                value.flags = MINE_PRIMARY_HAS_GATEWAY;
            *out = value;
            return 0;
        }
        const size_t ifaceLen = strnlen(properties.ifaceName, sizeof(out->interface_name));
        if (ifaceLen && ifaceLen < sizeof(out->interface_name) && properties.netAddrListSize > 0) {
            mine_primary_ipv4 value{};
            std::memcpy(value.interface_name, properties.ifaceName, ifaceLen);
            *out = value;
            return 0;
        }
    }
    mine_network_interface entry{};
    uint32_t caps = 0;
    if (fallbackUpInterface(entry, caps) && (caps & MINE_NETWORK_IPV4)) {
        mine_primary_ipv4 value{};
        std::memcpy(value.interface_name, entry.name, sizeof(value.interface_name));
        *out = value;
        return 0;
    }
    return networkError(ENOENT);
}

int nativeNetworkPathSnapshot(mine_network_path *out, mine_network_interface *interfaces, uint32_t capacity) {
    if (!out || (capacity && !interfaces)) return networkError(EFAULT);
    *out = {MINE_NETWORK_PATH_VERSION, 0, 0, 0, 0, 0};
    NetConn_NetHandle network{};
    NetConn_ConnectionProperties properties{};
    mine_network_interface entry{};
    uint32_t type = MINE_NETWORK_TYPE_OTHER;
    if (defaultNetwork(network, properties)) {
        for (int i = 0; i < properties.routeListSize && i < NETCONN_MAX_ROUTE_SIZE; ++i) {
            const auto &route = properties.routeList[i];
            if (!route.isDefaultRoute) continue;
            in6_addr destination{};
            if (ipv4Route(route)) out->capabilities |= MINE_NETWORK_IPV4;
            else if (inet_pton(AF_INET6, route.destination.address, &destination) == 1)
                out->capabilities |= MINE_NETWORK_IPV6;
        }
        if (!out->capabilities) {
            for (int i = 0; i < properties.netAddrListSize && i < NETCONN_MAX_ADDR_SIZE; ++i) {
                const auto &addr = properties.netAddrList[i].address;
                in_addr a4{};
                in6_addr a6{};
                if (inet_pton(AF_INET, addr, &a4) == 1) out->capabilities |= MINE_NETWORK_IPV4;
                else if (inet_pton(AF_INET6, addr, &a6) == 1) out->capabilities |= MINE_NETWORK_IPV6;
            }
        }
        out->satisfied = out->capabilities != 0;
        if (out->satisfied && (properties.dnsListSize > 0 || hasResolvConfNameserver()))
            out->capabilities |= MINE_NETWORK_DNS;
        NetConn_NetCapabilities capabilities{};
        if (!OH_NetConn_GetNetCapabilities(&network, &capabilities)) {
            for (int i = 0; i < capabilities.bearerTypesSize && i < NETCONN_MAX_BEARER_TYPE_SIZE; ++i) {
                const auto bearer = capabilities.bearerTypes[i];
                if (bearer == NETCONN_BEARER_WIFI) type = MINE_NETWORK_TYPE_WIFI;
                else if (bearer == NETCONN_BEARER_CELLULAR) type = MINE_NETWORK_TYPE_CELLULAR;
                else if (bearer == NETCONN_BEARER_ETHERNET) type = MINE_NETWORK_TYPE_WIRED;
            }
        }
        if (out->satisfied) out->used_types = 1u << type;
        const auto length = strnlen(properties.ifaceName, sizeof(entry.name));
        if (length && length < sizeof(entry.name)) {
            entry.index = if_nametoindex(properties.ifaceName);
            entry.type = type;
            std::memcpy(entry.name, properties.ifaceName, length);
        }
    }
    if (!out->satisfied) {
        uint32_t caps = 0;
        if (fallbackUpInterface(entry, caps) && caps) {
            out->capabilities = caps | (hasResolvConfNameserver() ? MINE_NETWORK_DNS : 0u);
            out->satisfied = 1;
            out->used_types = 1u << entry.type;
        }
    }
    if (!entry.index) return 0;
    out->count = 1;
    if (!capacity) return networkError(ERANGE);
    interfaces[0] = entry;
    return 0;
}

int nativeResolverSnapshot(mine_resolver_config *out) {
    if (!out) { guest_errno = darwin_errno(EFAULT); return -1; }
    NetConn_NetHandle network{};
    NetConn_ConnectionProperties properties{};
    mine_resolver_config value{};
    auto addServer = [&](const char *address) {
        if (!address || value.count >= 3) return;
        auto *bytes = value.servers[value.count];
        const uint16_t port = htons(53);
        if (inet_pton(AF_INET, address, bytes + 4) == 1) {
            bytes[0] = sizeof(sockaddr_in);
            bytes[1] = 2;
        } else if (inet_pton(AF_INET6, address, bytes + 8) == 1) {
            bytes[0] = sizeof(sockaddr_in6);
            bytes[1] = 30;
        } else {
            return;
        }
        std::memcpy(bytes + 2, &port, sizeof(port));
        ++value.count;
    };
    if (defaultNetwork(network, properties)) {
        for (int i = 0; i < properties.dnsListSize && i < NETCONN_MAX_ADDR_SIZE && value.count < 3; ++i) {
            const auto &address = properties.dnsList[i].address;
            if (strnlen(address, sizeof(address)) == sizeof(address)) continue;
            addServer(address);
        }
    }
    if (!value.count) {
        std::ifstream config("/etc/resolv.conf");
        std::string line;
        while (value.count < 3 && std::getline(config, line)) {
            std::istringstream fields(line);
            std::string key, address;
            if (fields >> key >> address && key == "nameserver") addServer(address.c_str());
        }
    }
    if (!value.count) { guest_errno = darwin_errno(ENODATA); return -1; }
    value.retrans = 5;
    value.retry = 2;
    value.ndots = 1;
    value.id = uint16_t(arc4random());
    value.options = 0x2c1; // Darwin RES_INIT | RES_DEFAULT.
    *out = value;
    return 0;
}

size_t nativeWifiInterfaces(const char *name, mine_wifi_interface *out, size_t capacity) {
    mine_wifi_interface found{};
    bool hasWifi = false;
    NetConn_NetHandle network{};
    NetConn_ConnectionProperties properties{};
    if (defaultNetwork(network, properties)) {
        NetConn_NetCapabilities capabilities{};
        bool isWifi = false;
        if (!OH_NetConn_GetNetCapabilities(&network, &capabilities)) {
            for (int i = 0; i < capabilities.bearerTypesSize && i < NETCONN_MAX_BEARER_TYPE_SIZE; ++i) {
                if (capabilities.bearerTypes[i] == NETCONN_BEARER_WIFI) {
                    isWifi = true;
                    break;
                }
            }
        }
        if (isWifi) {
            const char *iface = properties.ifaceName[0] ? properties.ifaceName : "wlan0";
            const size_t len = strnlen(iface, sizeof(found.name) - 1);
            std::memcpy(found.name, iface, len);
            found.name[len] = '\0';
            found.flags = MINE_WIFI_POWERED | MINE_WIFI_ASSOCIATED;
            found.mode = MINE_WIFI_MODE_STATION;
            found.phy = MINE_WIFI_PHY_11AX;
            found.frequency_mhz = 5180;
            found.transmit_100kbps = 8660;
            found.signal_dbm = -55;
            found.noise_dbm = -95;
            hasWifi = true;
        }
    }
    if (!hasWifi) {
        mine_network_interface fallback{};
        uint32_t caps = 0;
        if (fallbackUpInterface(fallback, caps) && fallback.type == MINE_NETWORK_TYPE_WIFI && fallback.name[0]) {
            const size_t len = strnlen(fallback.name, sizeof(found.name) - 1);
            std::memcpy(found.name, fallback.name, len);
            found.name[len] = '\0';
            found.flags = MINE_WIFI_POWERED | MINE_WIFI_ASSOCIATED;
            found.mode = MINE_WIFI_MODE_STATION;
            found.phy = MINE_WIFI_PHY_11AX;
            found.frequency_mhz = 5180;
            found.transmit_100kbps = 8660;
            found.signal_dbm = -55;
            found.noise_dbm = -95;
            hasWifi = true;
        }
    }
    if (!hasWifi) return 0;
    if (name && *name && std::strcmp(name, found.name) != 0) return 0;
    if (!out) return 1;
    if (capacity == 0) return 0;
    out[0] = found;
    return 1;
}
} // namespace mine::ohos
