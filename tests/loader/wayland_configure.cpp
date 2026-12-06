// SPDX-License-Identifier: MIT -- geometry advice vs focus/interactive state.
#include "platform/window_gl.hpp"
#include "../../sdk/include/mine/window_abi.h"
#include <wayland-client.h>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>
namespace mine{uintptr_t window_symbol(const std::string&);}
#define CHECK(x)do{if(!(x)){fprintf(stderr,"configure probe:%d:%s\n",__LINE__,#x);abort();}}while(0)
template<class T>T get(const char*n){auto p=mine::window_symbol(std::string("_mine_host_window_")+n);CHECK(p);return reinterpret_cast<T>(p);}
int main(){
 auto open=get<int(*)(int64_t,int32_t,int32_t,const char*)>("open");auto present=get<int(*)(int64_t,int32_t,int32_t,const uint32_t*)>("present");auto read=get<int(*)()>("read");auto next=get<int(*)(mine_window_event*)>("next");auto title=get<int(*)(int64_t,const char*)>("title");auto close=get<void(*)(int64_t)>("close");auto full=get<int(*)(int64_t)>("fullscreen_state");auto max=get<int(*)(int64_t)>("maximized_state");
 int appW=720,appH=1080,failures=0,phase=0;
 auto presentScaled=get<int(*)(int64_t,int32_t,int32_t,int32_t,const uint32_t*)>("present_scaled");
 auto paint=[&](int w,int h,int scale=1){
  std::vector<uint32_t>pixels(w*h*scale*scale,0xff286c93);
  CHECK(!(scale==1 ? present(1,w,h,pixels.data()) : presentScaled(1,w,h,scale,pixels.data())));
  appW=w;appH=h;
 };
 CHECK(!open(1,appW,appH,"Mine configure advice"));auto*d=mine::wayland_gl_display();CHECK(d);paint(appW,appH);CHECK(wl_display_roundtrip(d)>=0&&read()>=0);mine_window_event event{};while(next(&event)){}
 auto test=[&](const char*name,int w,int h,int active,unsigned modes,int expectedW,int expectedH,int expectedFlags=0,int expectedFull=0,int expectedMax=0){
  char text[128];snprintf(text,sizeof(text),"cf:%d:%d:%d:%d:%u",++phase,w,h,active,modes);CHECK(!title(1,text));CHECK(wl_display_roundtrip(d)>=0&&read()>=0);std::vector<mine_window_event>events;while(next(&event))if(event.kind==MINE_WIN_RESIZE)events.push_back(event);
  bool ok=expectedW?events.size()==1&&events[0].width==expectedW&&events[0].height==expectedH&&int(events[0].flags)==expectedFlags:events.empty();ok=ok&&full(1)==expectedFull&&max(1)==expectedMax;failures+=!ok;
  printf("{\"phase\":%d,\"name\":\"%s\",\"expected\":[%d,%d,%d],\"events\":[",phase,name,expectedW,expectedH,expectedFlags);for(size_t i=0;i<events.size();i++){if(i)putchar(',');printf("[%d,%d,%u]",events[i].width,events[i].height,events[i].flags);}printf("],\"fullscreen\":%d,\"maximized\":%d,\"ok\":%s}\n",full(1),max(1),ok?"true":"false");fflush(stdout);
  // Model a toolkit accepting genuine compositor resize events. Failed stale
  // advice is recorded but not allowed to define later authored expectations.
  if(expectedW && expectedMax) {
   // An old-size frame can still arrive after the compositor configured a
   // maximized size. Exercise it before the correctly scaled replacement.
   paint(appW,appH);
   CHECK(wl_display_roundtrip(d)>=0&&read()>=0);
  }
  if(expectedW)paint(expectedW,expectedH,expectedMax ? 2 : 1);
 };
 const unsigned resize=1u<<3,maximized=1u<<1,fullscreen=1u<<2,tiled=1u<<5;
 test("establish-active-hint",720,1080,1,0,0,0);
 paint(640,360);test("program-resize-then-focus-leave-same-hint",720,1080,0,0,0,0);
 test("program-resize-then-focus-enter-same-hint",720,1080,1,0,0,0);
 test("same-hint-without-focus-change-must-apply",720,1080,1,0,720,1080);
 paint(640,360);test("focus-leave-with-new-size-must-apply",760,1100,0,0,760,1100);
 paint(640,360);test("program-resize-then-focus-enter-new-last-hint",760,1100,1,0,0,0);
 test("interactive-resize-same-hint-must-apply",760,1100,0,resize,760,1100,MINE_WINDOW_FLAG_RESIZING);
 paint(640,360);test("active-change-during-interactive-same-hint",760,1100,1,resize,760,1100,MINE_WINDOW_FLAG_RESIZING);
 test("interactive-new-size",800,600,1,resize,800,600,MINE_WINDOW_FLAG_RESIZING);
 test("interactive-finished",800,600,1,0,800,600);
 paint(500,400);test("maximize-state-even-same-hint",800,600,0,maximized,800,600,MINE_WINDOW_FLAG_MAXIMIZED,0,1);
 paint(500,400);test("activation-within-maximized-same-hint",800,600,1,maximized,800,600,MINE_WINDOW_FLAG_MAXIMIZED,0,1);
 test("fullscreen-state-even-same-size",800,600,1,fullscreen,800,600,MINE_WINDOW_FLAG_FULLSCREEN,1,0);
 paint(500,400);test("activation-within-fullscreen-same-hint",800,600,0,fullscreen,800,600,MINE_WINDOW_FLAG_FULLSCREEN,1,0);
 test("fullscreen-exit-even-same-size",800,600,1,0,800,600,0,0,0);
 paint(500,400);test("tiling-state-even-same-hint",800,600,0,tiled,800,600);
 paint(500,400);test("activation-within-tiling-same-hint",800,600,1,tiled,800,600);
 test("exit-tiling-no-unneeded-resize",800,600,1,0,0,0);
 paint(500,400);test("activation-new-compositor-size",900,700,0,0,900,700);
 paint(500,400);test("zero-size-advice-retains-client-choice",0,0,1,0,0,0);
 test("zero-size-repeat-focus-retains-client-choice",0,0,0,0,0,0);
 test("one-axis-new-size-advice",0,650,1,0,500,650);
 paint(500,400);test("one-axis-repeated-focus-only-advice",0,650,0,0,0,0);
 test("one-axis-identical-state-advice-still-applies",0,650,0,0,500,650);
 CHECK(wl_display_roundtrip(d)>=0 && read()>=0);
 CHECK(!title(1,"damage-probe"));
 std::vector<uint32_t> damagePixels(134*22,0xff102030);
 auto pushDamageFrame=[&] { CHECK(!presentScaled(1,67,11,2,damagePixels.data())); };
 pushDamageFrame();
 damagePixels[2*134+17]=0xffabcdef;
 pushDamageFrame();
 CHECK(wl_display_roundtrip(d)>=0 && read()>=0);
 damagePixels[19*134+128]=0xff456789;
 pushDamageFrame();
 pushDamageFrame();
 CHECK(wl_display_roundtrip(d)>=0 && read()>=0);
 auto setOpaque = get<int(*)(int64_t,int)>("set_opaque");
 CHECK(!setOpaque(1, 0));
 pushDamageFrame();
 CHECK(wl_display_roundtrip(d)>=0 && read()>=0);
 auto openPopup = get<int(*)(int64_t,int64_t,const mine_window_popup_options*)>("popup_open");
 mine_window_popup_options popup{};
 popup.width = popup.height = 16;
 popup.anchor_width = popup.anchor_height = 1;
 CHECK(!openPopup(2, 1, &popup));
 CHECK(wl_display_roundtrip(d)>=0 && read()>=0);
 while (next(&event)) {}
 std::vector<uint32_t> popupPixels(16 * 16, 0xff286c93);
 CHECK(!present(2, 16, 16, popupPixels.data()));
 close(1);
 CHECK(!present(2, 16, 16, popupPixels.data()));
 bool popupClosed = false;
 while (next(&event)) {
  if (event.window != 2 || event.kind != MINE_WIN_CLOSE) continue;
  CHECK(!popupClosed && (event.flags & MINE_WINDOW_FLAG_POPUP));
  popupClosed = true;
 }
 CHECK(popupClosed && !present(2, 16, 16, popupPixels.data()));
 close(2);
 CHECK(present(2, 16, 16, popupPixels.data()) < 0);
 CHECK(wl_display_flush(d)>=0);
 printf("{\"summary\":true,\"phases\":%d,\"failures\":%d}\n",phase,failures);
 return failures?1:0;
}
