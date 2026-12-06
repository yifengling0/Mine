/* SPDX-License-Identifier: MIT -- authored loopback sockets only. */
#include <sys/socket.h>
#include <netinet/in.h>
#include <unistd.h>
#include <fcntl.h>
#include <poll.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <stddef.h>
static unsigned checks;
#define CHECK(x) do {++checks;if(!(x)){fprintf(stderr,"socket-error fail line %d errno %d: %s\n",__LINE__,errno,#x);return 1;}}while(0)
static int bound(struct sockaddr_in *a) {
 int s=socket(AF_INET,SOCK_STREAM,0);if(s<0)return -1;
 *a=(struct sockaddr_in){.sin_len=sizeof(*a),.sin_family=AF_INET,.sin_addr={0x0100007f}};
 if(bind(s,(void*)a,sizeof(*a))){close(s);return -1;}
 socklen_t n=sizeof(*a);if(getsockname(s,(void*)a,&n)){close(s);return -1;}return s;
}
static int connecting(struct sockaddr_in *a) {
 int s=socket(AF_INET,SOCK_STREAM,0);if(s<0)return -1;
 int f=fcntl(s,F_GETFL,0);if(f<0||fcntl(s,F_SETFL,f|O_NONBLOCK)){close(s);return -1;}
 sa_endpoints_t endpoints = {.sae_dstaddr = (void *)a, .sae_dstaddrlen = sizeof(*a)};
 errno=0;int q=connectx(s,&endpoints,SAE_ASSOCID_ANY,0,NULL,0,NULL,NULL);
 if(q && errno!=EINPROGRESS){close(s);return -1;}
 struct pollfd p={s,POLLOUT,0};if(poll(&p,1,2000)<1){close(s);return -1;}return s;
}
static int connectionFamily(void) {
 struct sockaddr_in destination;
 int listener = bound(&destination);
 CHECK(listener >= 0 && !listen(listener, 1));
 struct sockaddr_in source = destination;
 source.sin_port = 0;
 sa_endpoints_t endpoints = {.sae_srcaddr = (void *)&source, .sae_srcaddrlen = sizeof(source),
                              .sae_dstaddr = (void *)&destination, .sae_dstaddrlen = sizeof(destination)};
 int client = socket(AF_INET, SOCK_STREAM, 0);
 CHECK(client >= 0);
 const char first[] = "connect", second[] = "x";
 struct iovec vectors[] = {{(void *)first, sizeof(first) - 1}, {(void *)second, sizeof(second)}};
 size_t length = 99;
 CHECK(connectx(client, &endpoints, SAE_ASSOCID_ANY, 0, vectors, 2, NULL, NULL) == -1 &&
       errno == EINVAL);
 CHECK(connectx(client, &endpoints, SAE_ASSOCID_ANY, CONNECT_RESUME_ON_READ_WRITE,
                NULL, 0, NULL, NULL) == -1 && errno == EOPNOTSUPP);
 sae_connid_t connection = SAE_CONNID_ALL;
 CHECK(!connectx(client, &endpoints, SAE_ASSOCID_ANY, CONNECT_RESUME_ON_READ_WRITE,
                 vectors, 2, &length, &connection) && length == sizeof("connectx") &&
       connection == SAE_CONNID_ANY);
 struct sockaddr_in peer;
 socklen_t peerSize = sizeof(peer);
 int accepted = accept(listener, (void *)&peer, &peerSize);
 CHECK(accepted >= 0 && peer.sin_addr.s_addr == source.sin_addr.s_addr);
 char message[sizeof("connectx")];
 CHECK(recv(accepted, message, sizeof(message), MSG_WAITALL) == sizeof(message) &&
       !memcmp(message, "connectx", sizeof(message)));
 CHECK(!disconnectx(client, SAE_ASSOCID_ANY, SAE_CONNID_ANY));
 socklen_t addressSize = sizeof(peer);
 CHECK(getpeername(client, (void *)&peer, &addressSize) == -1 && errno == ENOTCONN);
 close(accepted);
 close(client);
 close(listener);
 int datagram = socket(AF_INET, SOCK_DGRAM, 0);
 CHECK(datagram >= 0);
 CHECK(!connectx(datagram, &endpoints, SAE_ASSOCID_ANY, 0, NULL, 0, NULL, NULL));
 CHECK(!disconnectx(datagram, SAE_ASSOCID_ANY, SAE_CONNID_ANY));
 CHECK(disconnectx(datagram, SAE_ASSOCID_ANY, SAE_CONNID_ANY) == -1 && errno == ENOTCONN);
 close(datagram);
 return 0;
}
int main(void) {
 CHECK(sizeof(socklen_t)==4);CHECK(SO_ERROR==0x1007);
 struct sockaddr_in a;int listener=bound(&a);CHECK(listener>=0);CHECK(!listen(listener,2));
 int value=-1;socklen_t n=4;CHECK(!getsockopt(listener,SOL_SOCKET,SO_ACCEPTCONN,&value,&n));CHECK(value==1&&n==4);
 int s=connecting(&a);CHECK(s>=0);errno=77;value=-1;n=4;CHECK(!getsockopt(s,SOL_SOCKET,SO_ERROR,&value,&n));CHECK(value==0&&n==4&&errno==77);int incoming=accept(listener,0,0);CHECK(incoming>=0);close(incoming);close(s);close(listener);
 int reserved=bound(&a);CHECK(reserved>=0);
 for(unsigned cap=0;cap<=8;cap++) {
  s=connecting(&a);CHECK(s>=0);unsigned char bytes[12];memset(bytes,0xa5,sizeof(bytes));n=cap;errno=77;
  CHECK(!getsockopt(s,SOL_SOCKET,SO_ERROR,bytes+2,&n));unsigned copied=cap<4?cap:4;CHECK(n==copied&&errno==77);
  int expected=ECONNREFUSED;CHECK(!memcmp(bytes+2,&expected,copied));for(unsigned j=0;j<2;j++)CHECK(bytes[j]==0xa5);for(unsigned j=2+copied;j<12;j++)CHECK(bytes[j]==0xa5);
  value=-1;n=4;CHECK(!getsockopt(s,SOL_SOCKET,SO_ERROR,&value,&n));CHECK(value==0&&n==4);close(s);
 }
 s=connecting(&a);CHECK(s>=0);n=8;CHECK(!getsockopt(s,SOL_SOCKET,SO_ERROR,0,&n));CHECK(n==0);value=-1;n=4;CHECK(!getsockopt(s,SOL_SOCKET,SO_ERROR,&value,&n));CHECK(value==0);close(s);close(reserved);
 value=0;n=4;errno=0;CHECK(getsockopt(-1,SOL_SOCKET,SO_ERROR,&value,&n)==-1);CHECK(errno==EBADF);
 int plain=socket(AF_INET,SOCK_STREAM,0);CHECK(plain>=0);errno=0;CHECK(getsockopt(plain,SOL_SOCKET,SO_ERROR,&value,0)==-1);CHECK(errno==EFAULT);
 n=4;errno=0;CHECK(getsockopt(plain,SOL_SOCKET,0x7777,&value,&n)==-1);CHECK(errno==ENOPROTOOPT);close(plain);
 if (connectionFamily()) return 1;
 printf("socket-error:%u checks ready connect refused clear translated partial null acceptconn\n",checks);return 0;
}
