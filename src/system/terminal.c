/* SPDX-License-Identifier: MIT */
#include <termios.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mine/terminal_abi.h>
#include <netdb.h>
#include <arpa/inet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <util.h>
extern int mine_host_terminal(int,int,struct mine_terminal_attributes *);
extern int mine_host_terminal_control(int, int, int);
_Static_assert(sizeof(struct termios)==sizeof(struct mine_terminal_attributes),"Darwin terminal ABI");
int tcgetattr(int fd,struct termios *tty){
    if(!tty){errno=EFAULT;return -1;}int e=mine_host_terminal(fd,-1,(struct mine_terminal_attributes *)tty);
    if(e)errno=e;return e?-1:0;
}
int tcsetattr(int fd,int action,const struct termios *tty){
    if(!tty){errno=EFAULT;return -1;}
    if((unsigned)(action&~TCSASOFT)>TCSAFLUSH){errno=EINVAL;return -1;}
    struct mine_terminal_attributes wire;memcpy(&wire,tty,sizeof(wire));
    int e=mine_host_terminal(fd,action,&wire);if(e)errno=e;return e?-1:0;
}

static int terminal_control(int fd, enum mine_terminal_operation operation, int argument)
{
    int error = mine_host_terminal_control(fd, operation, argument);
    if (error) {
        errno = error;
        return -1;
    }
    return 0;
}

int tcdrain(int fd) { return terminal_control(fd, MINE_TERMINAL_DRAIN, 0); }
int tcflush(int fd, int queue) { return terminal_control(fd, MINE_TERMINAL_FLUSH, queue); }
int tcflow(int fd, int action) { return terminal_control(fd, MINE_TERMINAL_FLOW, action); }
int tcsendbreak(int fd, int duration) { return terminal_control(fd, MINE_TERMINAL_SEND_BREAK, duration); }

int openpty(int *master, int *slave, char *name, struct termios *settings, struct winsize *window)
{
    if (!master || !slave || master == slave) {
        errno = EINVAL;
        return -1;
    }
    int controller = posix_openpt(O_RDWR | O_NOCTTY);
    if (controller < 0) return -1;
    int terminal = -1;
    char path[PATH_MAX];
    if (grantpt(controller) || unlockpt(controller)) goto failed;
    int error = ptsname_r(controller, path, sizeof(path));
    if (error) {
        errno = error;
        goto failed;
    }
    terminal = open(path, O_RDWR | O_NOCTTY);
    if (terminal < 0 ||
        (settings && tcsetattr(terminal, TCSANOW, settings)) ||
        (window && ioctl(terminal, TIOCSWINSZ, window))) goto failed;
    *master = controller;
    *slave = terminal;
    if (name) strcpy(name, path);
    return 0;

failed:
    error = errno;
    if (terminal >= 0) close(terminal);
    close(controller);
    errno = error;
    return -1;
}

speed_t cfgetispeed(const struct termios *tty){return tty->c_ispeed;}
speed_t cfgetospeed(const struct termios *tty){return tty->c_ospeed;}
int cfsetispeed(struct termios *tty,speed_t speed){tty->c_ispeed=speed;return 0;}
int cfsetospeed(struct termios *tty,speed_t speed){tty->c_ospeed=speed;return 0;}
void cfmakeraw(struct termios *tty) {
    tty->c_iflag&=~(IGNBRK|BRKINT|PARMRK|ISTRIP|INLCR|IGNCR|ICRNL|IXON);
    tty->c_oflag&=~OPOST;tty->c_lflag&=~(ECHO|ECHONL|ICANON|ISIG|IEXTEN);
    tty->c_cflag=(tty->c_cflag&~(CSIZE|PARENB))|CS8;tty->c_cc[VMIN]=1;tty->c_cc[VTIME]=0;
}
int lockf(int fd,int operation,off_t len) {
    struct flock lock={.l_len=len,.l_whence=SEEK_CUR,.l_type=operation==F_ULOCK?F_UNLCK:F_WRLCK};
    if(operation==F_TEST){
        if(fcntl(fd,F_GETLK,&lock)<0)return -1;
        if(lock.l_type!=F_UNLCK && lock.l_pid!=getpid()){errno=EAGAIN;return -1;}
        return 0;
    }
    if(operation!=F_ULOCK && operation!=F_LOCK && operation!=F_TLOCK){errno=EINVAL;return -1;}
    return fcntl(fd,operation==F_LOCK?F_SETLKW:F_SETLK,&lock);
}
static __thread struct servent service;
static __thread char serviceText[4096], *serviceAliases[128];
static struct servent *findService(const char *name,int port,const char *protocol) {
    FILE *file=fopen("/etc/services","r");if(!file)return NULL;
    const char *spaces=" \t\r\n";char *line=NULL;size_t capacity=0;int found=0;
    while(getline(&line,&capacity,file)>=0){
        char *comment=strchr(line,'#');if(comment)*comment=0;
        if(strlen(line)>=sizeof(serviceText))continue;
        strcpy(serviceText,line);
        char *ctx=NULL,*entry=strtok_r(serviceText,spaces,&ctx),*spec=strtok_r(NULL,spaces,&ctx);
        if(!entry||!spec)continue;
        char *proto=strchr(spec,'/');if(!proto)continue;*proto++=0;
        char *end=NULL;long number=strtol(spec,&end,10);
        if(*end||number<0||number>65535||(protocol && strcmp(protocol,proto)))continue;
        int net=htons((uint16_t)number);size_t count=0;int matching=name?!strcmp(name,entry):net==port;
        for(char *alias=strtok_r(NULL,spaces,&ctx);alias;alias=strtok_r(NULL,spaces,&ctx)) {
            if(name && !strcmp(name,alias))matching=1;
            if(count+1<sizeof(serviceAliases)/sizeof(*serviceAliases))serviceAliases[count++]=alias;
        }
        if(!matching)continue;
        serviceAliases[count]=NULL;service=(struct servent){entry,serviceAliases,net,proto};found=1;break;
    }
    free(line);fclose(file);return found?&service:NULL;
}
struct servent *getservbyname(const char *name,const char *protocol){return name?findService(name,0,protocol):NULL;}
struct servent *getservbyport(int port,const char *protocol){return findService(NULL,port,protocol);}
