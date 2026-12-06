// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/http_abi.h"
#include "http.hpp"
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <charconv>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <curl/curl.h>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unistd.h>
#include <vector>
namespace mine {
namespace {
struct Transfer {
    CURLM *multi = curl_multi_init();
    std::atomic<bool> canceled{false};
    std::vector<uint8_t> body;
    std::string headers;
    char diagnostic[CURL_ERROR_SIZE] = {};
    int output = -1;
    int header_status=0;
    bool headers_delivered=false;
    const mine_http_client *client=nullptr;
    ~Transfer() {
        if (multi)
            curl_multi_cleanup(multi);
    }
};
uintptr_t create() {
    static std::once_flag initialization;
    static CURLcode code = CURLE_FAILED_INIT;
    std::call_once(initialization, [] { code = curl_global_init(CURL_GLOBAL_DEFAULT); });
    if (code != CURLE_OK)
        return 0;
    auto t = std::unique_ptr<Transfer>(new (std::nothrow) Transfer());
    return t && t->multi ? reinterpret_cast<uintptr_t>(t.release()) : 0;
}
void destroy(uintptr_t h) {
    delete reinterpret_cast<Transfer *>(h);
}
void cancel(uintptr_t h) {
    auto *t = reinterpret_cast<Transfer *>(h);
    if (t) {
        t->canceled = true;
        curl_multi_wakeup(t->multi);
    }
}
size_t appendBody(char *p, size_t size, size_t count, void *opaque) {
    auto *t = static_cast<Transfer *>(opaque);
    if (t->canceled || (size && count > SIZE_MAX / size))
        return CURL_WRITEFUNC_ERROR;
    size_t bytes = size * count;
    if(t->client && t->client->receive_data)
        return t->client->receive_data(t->client->context,p,bytes) ? bytes : CURL_WRITEFUNC_ERROR;
    if (t->output >= 0) {
        size_t done = 0;
        while (done < bytes) {
            ssize_t n = write(t->output, p + done, bytes - done);
            if (n < 0 && errno == EINTR)
                continue;
            if (n <= 0)
                return CURL_WRITEFUNC_ERROR;
            done += n;
        }
    } else
        try {
            t->body.insert(t->body.end(), p, p + bytes);
        } catch (...) {
            return CURL_WRITEFUNC_ERROR;
        }
    return bytes;
}
size_t appendHeader(char *p, size_t size, size_t count, void *opaque) {
    auto *t = static_cast<Transfer *>(opaque);
    size_t n = size * count;
    std::string_view line(p, n);
    try {
        if (line.starts_with("HTTP/")) {
            t->headers.clear();
            t->header_status=0;
            t->headers_delivered=false;
            auto space=line.find(' ');
            if(space!=std::string_view::npos)
                std::from_chars(line.data()+space+1,line.data()+line.size(),t->header_status);
        } else if (n > 2)
            t->headers.append(p, n);
        else if(t->client && t->client->receive_headers && !t->headers_delivered) {
            t->headers_delivered=true;
            mine_http_response response={};
            response.status=t->header_status;response.expected_length=-1;
            response.headers=t->headers.data();response.header_length=t->headers.size();
            if(!t->client->receive_headers(t->client->context,&response))return CURL_WRITEFUNC_ERROR;
        }
    } catch (...) {
        return CURL_WRITEFUNC_ERROR;
    }
    return n;
}
int status(CURLcode c) {
    switch (c) {
    case CURLE_OK:
        return 0;
    case CURLE_URL_MALFORMAT:
        return -1000;
    case CURLE_UNSUPPORTED_PROTOCOL:
        return -1002;
    case CURLE_COULDNT_RESOLVE_HOST:
        return -1003;
    case CURLE_COULDNT_CONNECT:
    case CURLE_COULDNT_RESOLVE_PROXY:
        return -1004;
    case CURLE_OPERATION_TIMEDOUT:
        return -1001;
    case CURLE_PEER_FAILED_VERIFICATION:
        return -1202;
    case CURLE_SSL_CONNECT_ERROR:
    case CURLE_SSL_CACERT_BADFILE:
        return -1200;
    case CURLE_ABORTED_BY_CALLBACK:
        return -999;
    case CURLE_WRITE_ERROR:
        return -3003;
    default:
        return -1005;
    }
}
int performStream(uintptr_t handle,const mine_http_request *r,mine_http_response *out,
                   const mine_http_client *client) {
    auto *t = reinterpret_cast<Transfer *>(handle);
    if (!t || !r || !out || !r->url || !r->method)
        return -1000;
    *out = {};
    out->expected_length = -1;
    if (t->canceled)
        return -999;
    std::unique_ptr<CURL, decltype(&curl_easy_cleanup)> easy(curl_easy_init(), curl_easy_cleanup);
    if (!easy)
        return -1;
    t->body.clear();
    t->headers.clear();
    t->diagnostic[0] = 0;
    t->output = r->output_fd;
    t->client = client;
    curl_slist *raw = nullptr;
    struct HeaderOwner {
        curl_slist *&list;
        ~HeaderOwner() {
            curl_slist_free_all(list);
        }
    } owner{raw};
    try {
        for (size_t i = 0; i < r->header_count; i++) {
            std::string h = r->headers[i].name;
            const char *value = r->headers[i].value;
            h += *value ? ": " : ";";
            h += value;
            auto *next = curl_slist_append(raw, h.c_str());
            if (!next)
                return -1;
            raw = next;
        }
    } catch (const std::bad_alloc &) {
        return -1;
    }
    CURL *c = easy.get();
#define OPT(option, value)                                                                         \
    do {                                                                                           \
        CURLcode rc = curl_easy_setopt(c, option, value);                                          \
        if (rc != CURLE_OK)                                                                        \
            return status(rc);                                                                     \
    } while (0)
    OPT(CURLOPT_URL, r->url);
    OPT(CURLOPT_PROTOCOLS_STR, "http,https");
    OPT(CURLOPT_NOSIGNAL, 1L);
    // System defaults let libcurl read the host's protocol proxy and bypass settings.
    if (r->proxy_kind == MINE_HTTP_PROXY_DIRECT) {
        OPT(CURLOPT_PROXY, "");
    } else if (r->proxy_host && r->proxy_port > 0 && r->proxy_port <= 65535 &&
               (r->proxy_kind == MINE_HTTP_PROXY_HTTP || r->proxy_kind == MINE_HTTP_PROXY_SOCKS5)) {
        OPT(CURLOPT_PROXY, r->proxy_host);
        OPT(CURLOPT_PROXYPORT, long(r->proxy_port));
        OPT(CURLOPT_PROXYTYPE, r->proxy_kind == MINE_HTTP_PROXY_HTTP ? CURLPROXY_HTTP : CURLPROXY_SOCKS5_HOSTNAME);
        OPT(CURLOPT_NOPROXY, "");
    } else if (r->proxy_kind != MINE_HTTP_PROXY_SYSTEM) {
        return -1004;
    }
    OPT(CURLOPT_SUPPRESS_CONNECT_HEADERS, 1L);
    OPT(CURLOPT_FOLLOWLOCATION, 0L);
    OPT(CURLOPT_SSL_VERIFYPEER, 1L);
    OPT(CURLOPT_SSL_VERIFYHOST, 2L);
    if (r->ca_file && *r->ca_file) {
        OPT(CURLOPT_CAINFO, r->ca_file);
    } else {
#ifdef __OHOS__
        OPT(CURLOPT_CAINFO, "/etc/ssl/certs/cacert.pem");
        OPT(CURLOPT_CAPATH, static_cast<const char *>(nullptr));
#endif
    }
    if (std::isfinite(r->timeout) && r->timeout > 0) {
        long ms = (long)std::clamp(r->timeout * 1000., 1., double(INT32_MAX));
        OPT(CURLOPT_TIMEOUT_MS, ms);
    }
    OPT(CURLOPT_HTTPHEADER, raw);
    OPT(CURLOPT_ERRORBUFFER, t->diagnostic);
    OPT(CURLOPT_WRITEFUNCTION, appendBody);
    OPT(CURLOPT_WRITEDATA, t);
    OPT(CURLOPT_HEADERFUNCTION, appendHeader);
    OPT(CURLOPT_HEADERDATA, t);
    if (r->has_body) {
        OPT(CURLOPT_POSTFIELDS, r->length ? r->body : "");
        OPT(CURLOPT_POSTFIELDSIZE_LARGE, static_cast<curl_off_t>(r->length));
    }
    if (std::string_view(r->method) == "HEAD")
        OPT(CURLOPT_NOBODY, 1L);
    OPT(CURLOPT_CUSTOMREQUEST, r->method);
#undef OPT
    if (curl_multi_add_handle(t->multi, c) != CURLM_OK)
        return -1;
    struct Attached {
        CURLM *m;
        CURL *easy;
        ~Attached() {
            curl_multi_remove_handle(m, easy);
        }
    } attached{t->multi, c};
    int active = 0;
    CURLMcode m;
    do {
        m = curl_multi_perform(t->multi, &active);
        if (m != CURLM_OK || !active || t->canceled)
            break;
        m = curl_multi_poll(t->multi, nullptr, 0, 1000, nullptr);
    } while (m == CURLM_OK && !t->canceled);
    if (t->canceled)
        return -999;
    if (m != CURLM_OK)
        return -1005;
    int remaining = 0;
    CURLMsg *msg;
    CURLcode code = CURLE_FAILED_INIT;
    while ((msg = curl_multi_info_read(t->multi, &remaining)))
        if (msg->easy_handle == c && msg->msg == CURLMSG_DONE)
            code = msg->data.result;
    long response = 0;
    curl_off_t length = -1;
    curl_easy_getinfo(c, CURLINFO_RESPONSE_CODE, &response);
    curl_easy_getinfo(c, CURLINFO_CONTENT_LENGTH_DOWNLOAD_T, &length);
    out->status = response;
    out->expected_length = length;
    out->data = t->body.data();
    out->length = t->body.size();
    out->headers = t->headers.data();
    out->header_length = t->headers.size();
    out->diagnostic = t->diagnostic[0] ? t->diagnostic : curl_easy_strerror(code);
    if(code!=CURLE_OK || std::getenv("MINE_TRACE_HTTP"))
        std::fprintf(stderr,"mine: http %s %s status=%ld bytes=%zu result=%d tls=%s diag=%s\n",
            r->method?r->method:"GET",r->url?r->url:"?",response,(size_t)t->body.size(),
            (int)code,r->ca_file&&*r->ca_file?"verified-ca":"system",
            out->diagnostic?out->diagnostic:"");
    return status(code);
}
int perform(uintptr_t handle,const mine_http_request *r,mine_http_response *out) {
    return performStream(handle,r,out,nullptr);
}
} // namespace
int http_fetch_certificate(const char *url,double timeout,size_t limit,std::vector<uint8_t> &body) {
    if(!url||!*url||!limit||!std::isfinite(timeout)||timeout<=0)return -1000;
    const uintptr_t handle=create();
    if(!handle)return -1;
    struct Owner {uintptr_t handle;~Owner(){destroy(handle);}} owner{handle};
    struct Sink {std::vector<uint8_t> &body;size_t limit;} sink{body,limit};
    const mine_http_client client{&sink,nullptr,[](void *context,const void *data,size_t size)->int {
        auto &sink=*static_cast<Sink *>(context);
        if(size>sink.limit-sink.body.size())return 0;
        try {const auto *bytes=static_cast<const uint8_t *>(data);sink.body.insert(sink.body.end(),bytes,bytes+size);}
        catch(const std::bad_alloc &){return 0;}
        return 1;
    }};
    std::string current(url);
    const auto deadline=std::chrono::steady_clock::now()+std::chrono::duration<double>(timeout);
    for(unsigned redirects=0;redirects<=3;++redirects) {
        body.clear();
        mine_http_request request{};
        request.url=current.c_str();request.method="GET";request.output_fd=-1;
        request.timeout=std::chrono::duration<double>(deadline-std::chrono::steady_clock::now()).count();
        if(request.timeout<=0)return -1001;
        // Match the host verifier's conventional environment override without
        // adding a certificate obtained from the network to any trust store.
        request.ca_file=std::getenv("SSL_CERT_FILE");
        mine_http_response response{};
        const int result=performStream(handle,&request,&response,&client);
        if(result)return result;
        if(response.status==200)return 0;
        if(redirects==3 || (response.status!=301&&response.status!=302&&response.status!=303&&response.status!=307&&response.status!=308))return -1005;
        std::string location;
        std::string_view headers(response.headers,response.header_length);
        while(!headers.empty()) {
            const auto end=headers.find('\n');auto line=headers.substr(0,end);
            const auto colon=line.find(':');
            if(colon==8) {
                auto name=std::string(line.substr(0,8));
                for(auto &c:name)if(c>='A'&&c<='Z')c+=32;
                if(name=="location") {
                    line.remove_prefix(9);
                    while(!line.empty()&&(line.front()==' '||line.front()=='\t'))line.remove_prefix(1);
                    while(!line.empty()&&(line.back()=='\r'||line.back()==' '||line.back()=='\t'))line.remove_suffix(1);
                    location=line;break;
                }
            }
            if(end==headers.npos)break;
            headers.remove_prefix(end+1);
        }
        if(location.empty())return -1000;
        std::unique_ptr<CURLU,decltype(&curl_url_cleanup)> parsed(curl_url(),curl_url_cleanup);
        if(!parsed || curl_url_set(parsed.get(),CURLUPART_URL,current.c_str(),0)!=CURLUE_OK ||
            curl_url_set(parsed.get(),CURLUPART_URL,location.c_str(),0)!=CURLUE_OK)return -1000;
        char *next=nullptr;
        if(curl_url_get(parsed.get(),CURLUPART_URL,&next,0)!=CURLUE_OK)return -1000;
        std::unique_ptr<char,decltype(&curl_free)> text(next,curl_free);
        current=text.get();
    }
    return -1005;
}
uintptr_t http_symbol(const std::string &s) {
    if (s == "_mine_host_http_create")
        return reinterpret_cast<uintptr_t>(&create);
    if (s == "_mine_host_http_destroy")
        return reinterpret_cast<uintptr_t>(&destroy);
    if (s == "_mine_host_http_cancel")
        return reinterpret_cast<uintptr_t>(&cancel);
    if (s == "_mine_host_http_perform")
        return reinterpret_cast<uintptr_t>(&perform);
    if (s == "_mine_host_http_perform_stream")
        return reinterpret_cast<uintptr_t>(&performStream);
    return 0;
}
} // namespace mine
