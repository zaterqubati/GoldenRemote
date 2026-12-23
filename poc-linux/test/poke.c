// test tool: a "human hand" on the employee's local desktop (mouse + keyboard)
#include <X11/Xlib.h>
#include <X11/keysym.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <time.h>
#include <X11/Xutil.h>
static double now(){struct timespec t;clock_gettime(1,&t);return t.tv_sec*1e3+t.tv_nsec/1e6;}
static unsigned long sum(Display*D,int x,int y,int w,int h){XImage*i=XGetImage(D,DefaultRootWindow(D),x,y,w,h,AllPlanes,ZPixmap);unsigned long s=5381;for(int k=0;k<i->bytes_per_line*h;k++)s=s*33+(unsigned char)i->data[k];XDestroyImage(i);return s;}
extern int XTestFakeMotionEvent(Display*,int,int,int,unsigned long);extern int XTestFakeButtonEvent(Display*,unsigned,Bool,unsigned long);extern int XTestFakeKeyEvent(Display*,unsigned,Bool,unsigned long);
int main(int c,char**v){Display*D=XOpenDisplay(0);if(!D)return 2;
 for(int i=1;i<c;i++){if(!strcmp(v[i],"click")){int x=atoi(v[++i]),y=atoi(v[++i]);XTestFakeMotionEvent(D,-1,x,y,0);XSync(D,0);usleep(50000);XTestFakeButtonEvent(D,1,1,0);XSync(D,0);usleep(50000);XTestFakeButtonEvent(D,1,0,0);XSync(D,0);usleep(250000);}
  else if(!strcmp(v[i],"count")){Window r,q,*k;unsigned n,m=0;XQueryTree(D,DefaultRootWindow(D),&r,&q,&k,&n);for(unsigned j=0;j<n;j++){XWindowAttributes a;if(XGetWindowAttributes(D,k[j],&a)&&a.map_state==IsViewable&&a.width>3)m++;}printf("%u\n",m);}
  else if(!strcmp(v[i],"lat")){int x=atoi(v[++i]),y=atoi(v[++i]),w=atoi(v[++i]),h=atoi(v[++i]);KeyCode k=XKeysymToKeycode(D,XK_x);for(int n=0;n<20;n++){unsigned long a=sum(D,x,y,w,h);double t=now();XTestFakeKeyEvent(D,k,1,0);XTestFakeKeyEvent(D,k,0,0);XSync(D,0);while(sum(D,x,y,w,h)==a&&now()-t<5000)usleep(500);printf("%.0f ",now()-t);usleep(400000);}puts("");}
  else if(!strcmp(v[i],"drag")){int x=atoi(v[++i]),y=atoi(v[++i]),X=atoi(v[++i]),Y=atoi(v[++i]);XTestFakeMotionEvent(D,-1,x,y,0);XTestFakeButtonEvent(D,1,1,0);XSync(D,0);usleep(50000);XTestFakeMotionEvent(D,-1,X,Y,0);XSync(D,0);usleep(50000);XTestFakeButtonEvent(D,1,0,0);XSync(D,0);usleep(100000);}
  else if(!strcmp(v[i],"type")){for(char*s=v[++i];*s;s++){KeyCode k=XKeysymToKeycode(D,*s==' '?XK_space:*s);XTestFakeKeyEvent(D,k,1,0);XTestFakeKeyEvent(D,k,0,0);XSync(D,0);usleep(40000);}}
  else if(!strcmp(v[i],"sym")){char*s=strtok(v[++i],",");for(;s;s=strtok(0,",")){KeySym k=strtoul(s,0,16),m[2]={k,k};XChangeKeyboardMapping(D,250,2,m,1);XSync(D,0);usleep(150000);XTestFakeKeyEvent(D,250,1,0);XTestFakeKeyEvent(D,250,0,0);XSync(D,0);usleep(150000);}}}
 return 0;}
