// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/terminal_abi.h"
#include <algorithm>
#include <cerrno>
#include <cstdint>
#include <cstring>
#include <string>
#include <termios.h>
namespace mine {
int darwin_errno(int);
namespace {
struct Flag {uint32_t guest;tcflag_t native;};
constexpr Flag iflag[]={{0x00000001,IGNBRK},{0x00000002,BRKINT},{0x00000004,IGNPAR},{0x00000008,PARMRK},{0x00000010,INPCK},{0x00000020,ISTRIP},{0x00000040,INLCR},{0x00000080,IGNCR},{0x00000100,ICRNL},{0x00000200,IXON},{0x00000400,IXOFF},{0x00000800,IXANY},{0x00002000,IMAXBEL},{0x00004000,IUTF8}};
constexpr Flag oflag[]={{0x00000001,OPOST},{0x00000002,ONLCR},{0x00000010,OCRNL},{0x00000020,ONOCR},{0x00000040,ONLRET},{0x00000080,OFILL},{0x00020000,OFDEL}};
constexpr Flag cflag[]={{0x00000400,CSTOPB},{0x00000800,CREAD},{0x00001000,PARENB},{0x00002000,PARODD},{0x00004000,HUPCL},{0x00008000,CLOCAL}};
constexpr Flag lflag[]={{0x00000001,ECHOKE},{0x00000002,ECHOE},{0x00000004,ECHOK},{0x00000008,ECHO},{0x00000010,ECHONL},{0x00000020,ECHOPRT},{0x00000040,ECHOCTL},{0x00000080,ISIG},{0x00000100,ICANON},{0x00000400,IEXTEN},{0x00000800,EXTPROC},{0x00400000,TOSTOP},{0x00800000,FLUSHO},{0x20000000,PENDIN},{0x80000000,NOFLSH}};
constexpr Flag rate[]={
    {0,B0},{50,B50},{75,B75},{110,B110},{134,B134},{150,B150},{200,B200},{300,B300},{600,B600},{1200,B1200},{1800,B1800},{2400,B2400},{4800,B4800},{9600,B9600},{19200,B19200},{38400,B38400},{57600,B57600},{115200,B115200},{230400,B230400}
};
constexpr Flag chars[]={{0,VEOF},{1,VEOL},{2,VEOL2},{3,VERASE},{4,VWERASE},{5,VKILL},{6,VREPRINT},{8,VINTR},{9,VQUIT},{10,VSUSP},{12,VSTART},{13,VSTOP},{14,VLNEXT},{15,VDISCARD},{16,VMIN},{17,VTIME}};
template<size_t N> uint64_t toGuest(tcflag_t flags,const Flag (&table)[N]) {
    uint64_t out=0;for(auto item:table)if(flags&item.native)out|=item.guest;return out;
}
template<size_t N> void toHost(tcflag_t &flags,uint64_t requested,const Flag (&table)[N]) {
    for(auto item:table){if(requested&item.guest)flags|=item.native;else flags&=~item.native;}
}
unsigned speed(speed_t value) {for(auto item:rate)if(item.native==value)return item.guest;return 0;}
int terminal(int fd,int action,mine_terminal_attributes *out) {
    if(!out)return 22;
    termios tty{};
    if(tcgetattr(fd,&tty)<0)return darwin_errno(errno);
    const tcflag_t widths[]={CS5,CS6,CS7,CS8};
    if(action<0) {
        *out={};out->iflag=toGuest(tty.c_iflag,iflag);out->oflag=toGuest(tty.c_oflag,oflag);
        if((tty.c_oflag&TABDLY)==TAB3)out->oflag|=4;
        out->cflag=toGuest(tty.c_cflag,cflag);out->lflag=toGuest(tty.c_lflag,lflag);
        for(unsigned i=0;i<4;i++)if((tty.c_cflag&CSIZE)==widths[i])out->cflag|=i<<8;
        if(tty.c_cflag&CRTSCTS)out->cflag|=0x30000;
        std::fill_n(out->chars,20,255);
        for(auto item:chars)out->chars[item.guest]=tty.c_cc[item.native]||item.native==VMIN||item.native==VTIME?tty.c_cc[item.native]:255;
        out->ispeed=speed(cfgetispeed(&tty));out->ospeed=speed(cfgetospeed(&tty));return 0;
    }
    if((action&~16)>2)return 22;
    toHost(tty.c_iflag,out->iflag,iflag);toHost(tty.c_oflag,out->oflag,oflag);toHost(tty.c_lflag,out->lflag,lflag);
    tty.c_oflag=(tty.c_oflag&~TABDLY)|((out->oflag&4)?TAB3:0);
    if(!(action&16)) {
        toHost(tty.c_cflag,out->cflag,cflag);
        tty.c_cflag=(tty.c_cflag&~CSIZE)|widths[(out->cflag>>8)&3];
        if(out->cflag&0x30000)tty.c_cflag|=CRTSCTS;else tty.c_cflag&=~CRTSCTS;
        bool input=false,output=false;
        for(auto item:rate){
            if(out->ispeed==item.guest){if(cfsetispeed(&tty,item.native))return darwin_errno(errno);input=true;}
            if(out->ospeed==item.guest){if(cfsetospeed(&tty,item.native))return darwin_errno(errno);output=true;}
        }
        if(!input||!output)return 22;
    }
    for(auto item:chars)tty.c_cc[item.native]=out->chars[item.guest]==255 && item.native!=VMIN && item.native!=VTIME?0:out->chars[item.guest];
    const int operations[]={TCSANOW,TCSADRAIN,TCSAFLUSH};
    return tcsetattr(fd,operations[action&~16],&tty)<0 ? darwin_errno(errno):0;
}
int terminal_control(int fd, int operation, int argument)
{
    int result;
    switch (operation) {
    case MINE_TERMINAL_DRAIN:
        result = ::tcdrain(fd);
        break;
    case MINE_TERMINAL_FLUSH: {
        constexpr int queues[] = {TCIFLUSH, TCOFLUSH, TCIOFLUSH};
        if (argument < 1 || argument > 3)
            return darwin_errno(EINVAL);
        result = ::tcflush(fd, queues[argument - 1]);
        break;
    }
    case MINE_TERMINAL_FLOW: {
        constexpr int actions[] = {TCOOFF, TCOON, TCIOFF, TCION};
        if (argument < 1 || argument > 4)
            return darwin_errno(EINVAL);
        result = ::tcflow(fd, actions[argument - 1]);
        break;
    }
    case MINE_TERMINAL_SEND_BREAK:
        result = ::tcsendbreak(fd, argument);
        break;
    default:
        return darwin_errno(EINVAL);
    }
    return result < 0 ? darwin_errno(errno) : 0;
}
}

uintptr_t terminal_symbol(const std::string &name)
{
    if (name == "_mine_host_terminal")
        return reinterpret_cast<uintptr_t>(&terminal);
    if (name == "_mine_host_terminal_control")
        return reinterpret_cast<uintptr_t>(&terminal_control);
    return 0;
}
}
