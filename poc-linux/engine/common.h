// Golden Remote PoC - framing shared by agent and viewer: [u32 len][u8 type][u32 win][payload]
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/keysym.h>
#include <zlib.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static void wr(const void*b,size_t n){const char*p=b;while(n){ssize_t r=write(1,p,n);if(r<=0)exit(0);p+=r;n-=r;}}
static void msg(char t,uint32_t win,const void*p,uint32_t n){uint8_t h[9];uint32_t l=n+5;memcpy(h,&l,4);h[4]=t;memcpy(h+5,&win,4);wr(h,9);if(n)wr(p,n);}
static uint8_t*ib;static size_t in_n,in_cap;
// read whatever is available on stdin, dispatch whole messages
static void pump(void(*cb)(char,uint32_t,uint8_t*,uint32_t)){
  if(in_cap-in_n<65536){in_cap=in_cap*2+262144;ib=realloc(ib,in_cap);}
  ssize_t r=read(0,ib+in_n,in_cap-in_n);if(r<=0)exit(0);in_n+=r;size_t o=0;
  while(in_n-o>=4){uint32_t l;memcpy(&l,ib+o,4);if(l<5||l>64u<<20)exit(3);if(in_n-o<4+(size_t)l)break;
    uint32_t w;memcpy(&w,ib+o+5,4);cb(ib[o+4],w,ib+o+9,l-5);o+=4+l;}
  memmove(ib,ib+o,in_n-o);in_n-=o;}
static int xerr(Display*d,XErrorEvent*e){(void)d;(void)e;return 0;}
