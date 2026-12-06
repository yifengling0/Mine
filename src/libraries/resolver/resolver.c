/* SPDX-License-Identifier: MIT -- own Darwin resolver config / ownership APIs. */
#include <resolv.h>
#include <mine/resolver_abi.h>
#include <pthread.h>
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
_Static_assert(sizeof(struct __res_9_state)==552,"Darwin LP64 resolver552");
_Static_assert(offsetof(struct __res_9_state,dnsrch)==72&&offsetof(struct __res_9_state,_u)==512&&offsetof(struct __res_9_state,_rnd)==544,"Darwin LP64 fields");
_Static_assert(sizeof(union res_9_sockaddr_union)==128&&sizeof(struct sockaddr_in)==16&&sizeof(struct sockaddr_in6)==28,"Darwin sockaddr values");
extern int mine_host_resolver_snapshot(struct mine_resolver_config *);
struct OwnedResolver {
    res_9_state owner;
    union res_9_sockaddr_union servers[3];
    char search[6][256];
    struct OwnedResolver *next;
};
static pthread_mutex_t lock=PTHREAD_MUTEX_INITIALIZER;
static struct OwnedResolver *owned;
struct __res_9_state _res={._vcsock=-1};
static struct OwnedResolver **find(res_9_state state){struct OwnedResolver**p=&owned;while(*p&&(*p)->owner!=state)p=&(*p)->next;return p;}
static void discard(res_9_state state) {
    struct OwnedResolver**p=find(state);if(*p){struct OwnedResolver*old=*p;*p=old->next;free(old);}
}
static void close_sockets(res_9_state state) {
    if (!(state->options&RES_INIT))
        return;
    if (state->_vcsock>=0) {
        close(state->_vcsock);
        state->_vcsock=-1;
        state->_flags&=~3u; /* RES_F_VC | RES_F_CONN */
    }
    for (unsigned i=0;i<state->_u._ext.nscount&&i<MAXNS;i++) {
        if (state->_u._ext.nssocks[i]>=0) {
            close(state->_u._ext.nssocks[i]);
            state->_u._ext.nssocks[i]=-1;
        }
    }
}
static int init_resolver(res_9_state state,int preserve_options) {
    if(!state){errno=EFAULT;return-1;}
    struct mine_resolver_config snapshot;
    if(mine_host_resolver_snapshot(&snapshot))return-1;
    if(snapshot.count<1||snapshot.count>3||snapshot.ndots<0||snapshot.ndots>15){errno=EINVAL;return-1;}
    struct OwnedResolver*entry=calloc(1,sizeof(*entry));if(!entry){errno=ENOMEM;return-1;}
    entry->owner=state;
    memcpy(entry->servers,snapshot.servers,sizeof(entry->servers));memcpy(entry->search,snapshot.search,sizeof(entry->search));
    pthread_mutex_lock(&lock);
    if (*find(state))
        close_sockets(state);
    if (preserve_options) {
        if (state->retrans) snapshot.retrans=state->retrans;
        if (state->retry) snapshot.retry=state->retry;
        if (state->options&RES_INIT) snapshot.options=state->options;
    }
    discard(state);
    memset(state,0,sizeof(*state));
    state->retrans=snapshot.retrans;state->retry=snapshot.retry;state->options=(unsigned long)snapshot.options|RES_INIT;state->nscount=snapshot.count;state->id=snapshot.id;state->ndots=snapshot.ndots;state->nsort=snapshot.sort_count;state->_vcsock=-1;state->_pad=9;
    for(unsigned i=0;i<3;i++){state->_u._ext.nssocks[i]=-1;if(entry->servers[i].sin.sin_family==AF_INET)state->nsaddr_list[i]=entry->servers[i].sin;}
    memcpy(state->defdname,snapshot.domain,sizeof(state->defdname));
    for(unsigned i=0;i<6;i++)if(entry->search[i][0])state->dnsrch[i]=entry->search[i];
    for(unsigned i=0;i<state->nsort;i++){state->sort_list[i].addr.s_addr=snapshot.sort[i].address;state->sort_list[i].mask=snapshot.sort[i].mask;}
    state->_u._ext.ext=(struct __res_9_state_ext *)entry;entry->next=owned;owned=entry;pthread_mutex_unlock(&lock);return 0;
}
int res_9_ninit(res_9_state state) { return init_resolver(state,0); }
int res_9_init(void) { return init_resolver(&_res,1); }
void res_9_nclose(res_9_state state) {
    if (!state)return;
    pthread_mutex_lock(&lock);
    close_sockets(state);
    pthread_mutex_unlock(&lock);
}
void res_9_close(void) { res_9_nclose(&_res); }
int res_9_getservers(res_9_state state,union res_9_sockaddr_union *set,int capacity) {
    if(!state){errno=EFAULT;return-1;}
    if(capacity>0&&!set){errno=EFAULT;return-1;}
    pthread_mutex_lock(&lock);int count=state->nscount;
    if(count<0||count>3){pthread_mutex_unlock(&lock);errno=EINVAL;return-1;}
    struct OwnedResolver*entry=*find(state);
    for(int i=0;i<count&&i<capacity;i++){
        const union res_9_sockaddr_union*address=entry?&entry->servers[i]:NULL;
        if(address&&address->sin.sin_family==AF_INET6)memcpy(&set[i].sin6,&address->sin6,sizeof(set[i].sin6));
        else if(address&&address->sin.sin_family==AF_INET)memcpy(&set[i].sin,&address->sin,sizeof(set[i].sin));
        else if(state->nsaddr_list[i].sin_family==AF_INET)memcpy(&set[i].sin,&state->nsaddr_list[i],sizeof(set[i].sin));
        else set[i].sin.sin_family=0;
    }
    pthread_mutex_unlock(&lock);return count;
}
void res_9_ndestroy(res_9_state state) {
    if(!state)return;
    pthread_mutex_lock(&lock);
    close_sockets(state);
    discard(state);state->_u._ext.ext=NULL;state->_u._ext.nscount=0;
    for(unsigned i=0;i<3;i++)state->_u._ext.nssocks[i]=-1;
    for(unsigned i=0;i<7;i++)state->dnsrch[i]=NULL;
    state->_vcsock=-1;state->_flags=0;state->_rnd=NULL;state->options&=~RES_INIT;
    pthread_mutex_unlock(&lock);
}

/* Dynamic callers also probe the Unix spellings. Their nclose releases the
 * resolver allocations as well as any open sockets. */
#undef res_init
#undef res_ninit
#undef res_nclose
int res_init(void) { return res_9_init(); }
int __res_init(void) { return res_9_init(); }
int res_ninit(res_9_state state) { return res_9_ninit(state); }
int __res_ninit(res_9_state state) { return res_9_ninit(state); }
void res_nclose(res_9_state state) { res_9_ndestroy(state); }
void __res_nclose(res_9_state state) { res_9_ndestroy(state); }

void *dns_parse_resource_record(const char *buf, uint32_t len) {
    (void)buf; (void)len;
    return NULL;
}
void dns_free_resource_record(void *r) {
    free(r);
}
