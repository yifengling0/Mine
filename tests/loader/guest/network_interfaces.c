/* SPDX-License-Identifier: MIT -- owned public ABI and address conversion checks. */
#include <net/if.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#include <errno.h>
_Static_assert(sizeof(struct if_nameindex)==16,"Darwin if_nameindex size");
_Static_assert(offsetof(struct if_nameindex,if_name)==8,"Darwin if_nameindex pointer");
_Static_assert(sizeof(struct in6_addr)==16,"Darwin IPv6 address data");
int main(void){int good=1,checks=0;unsigned names=0;
 for(int pass=0;pass<64;pass++){struct if_nameindex*l=if_nameindex();if(!l)return 2;unsigned count=0;
  while(l[count].if_index){if(!l[count].if_name||!l[count].if_name[0]||if_nametoindex(l[count].if_name)!=l[count].if_index)good=0;count++;}
  if(l[count].if_name)good=0;names=count;if_freenameindex(l);checks++;
 }
 errno=0;good=good&&!if_nametoindex("MineAbsent123")&&errno!=0;checks++;
 unsigned char bytes[16],saved[16];memset(bytes,0xa5,sizeof(bytes));memcpy(saved,bytes,sizeof(bytes));errno=37;good=good&&inet_pton(2,"999.2.3.4",bytes)==0&&!memcmp(bytes,saved,16)&&errno==37;checks++;
 good=good&&inet_pton(2,"192.0.2.9",bytes)==1&&bytes[0]==192&&bytes[1]==0&&bytes[2]==2&&bytes[3]==9;checks++;
 good=good&&inet_pton(30,"2001:db8::1234",bytes)==1&&bytes[0]==0x20&&bytes[1]==1&&bytes[2]==0xd&&bytes[3]==0xb8&&bytes[14]==0x12&&bytes[15]==0x34;checks++;
 good=good&&inet_pton(30,"::ffff:192.0.2.9",bytes)==1&&bytes[10]==255&&bytes[11]==255&&bytes[12]==192&&bytes[15]==9;checks++;
 memset(bytes,0xa5,sizeof(bytes));memcpy(saved,bytes,sizeof(bytes));errno=0;good=good&&inet_pton(55,"::1",bytes)==-1&&errno==EAFNOSUPPORT&&!memcmp(bytes,saved,16);checks++;
 unsigned char zero[16]={0};good=good&&!memcmp(&in6addr_any,zero,16);checks++;
 struct in_addr loopback;
 good=good&&inet_pton(AF_INET,"127.0.0.1",&loopback)==1;
 struct hostent *local=good?gethostbyaddr(&loopback,sizeof(loopback),AF_INET):NULL;
 good=good&&local&&local->h_name&&local->h_length==4&&local->h_addrtype==AF_INET&&
     local->h_addr_list&&local->h_addr&&!memcmp(local->h_addr,&loopback,sizeof(loopback));checks++;
 good=good&&!gethostbyaddr(&loopback,1,AF_INET)&&h_errno==NO_RECOVERY&&hstrerror(h_errno)[0];checks++;
 struct protoent *protocol=getprotobyname("tcp");
 good=good&&protocol&&protocol->p_proto==IPPROTO_TCP;checks++;
 protocol=getprotobynumber(IPPROTO_UDP);
 good=good&&protocol&&protocol->p_name&&!strcmp(protocol->p_name,"udp");checks++;
 printf("{\"case\":\"interfaces_and_address_data\",\"checks\":%d,\"interface_count\":%u,\"pass\":%d}\n",checks,names,good);return good?0:1;}
