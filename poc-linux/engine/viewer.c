// Client viewer: opens ONE LOCAL WINDOW per remote window on the employee's own desktop.
#include "common.h"
#define TB 28
typedef struct{uint32_t id;Window f,c;Pixmap p;int w,h,lx,ly,rx,ry,ovr;char t[256];}V;
static V vs[256];static int nv,off,dx,dy;static Display*D;static Window root;static GC gc;static XFontStruct*fn;
static V*byid(uint32_t i){for(int k=0;k<nv;k++)if(vs[k].id==i)return vs+k;return 0;}static V*bywin(Window w){for(int k=0;k<nv;k++)if(vs[k].c==w||vs[k].f==w)return vs+k;return 0;}
static void bar(V*v){if(v->ovr)return;XSetForeground(D,gc,off?0x8a8a8a:0x1f4e79);XFillRectangle(D,v->f,gc,0,0,v->w,TB);XSetForeground(D,gc,0xffffff);char s[320];snprintf(s,320,"%s%s",v->t,off?"   [reconnecting...]":"");XDrawString(D,v->f,gc,10,19,s,strlen(s));XDrawString(D,v->f,gc,v->w-19,19,"X",1);}
static void kill_(V*v){XDestroyWindow(D,v->f);XFreePixmap(D,v->p);*v=vs[--nv];}
static void on(char t,uint32_t id,uint8_t*p,uint32_t n){V*v=byid(id);
  if(t=='N'&&n>=20){int32_t a[5];memcpy(a,p,20);if(a[2]<1||a[3]<1||a[2]>8192||a[3]>8192)return;int nu=!v;if(nu){if(nv==256)return;v=vs+nv++;memset(v,0,sizeof*v);v->id=id;v->ovr=a[4];}
    int bh=v->ovr?0:TB;n-=20;if(n>255)n=255;memcpy(v->t,p+20,n);v->t[n]=0;
    if(nu){v->lx=a[0]+(v->ovr?dx:0);v->ly=a[1]+(v->ovr?dy:0);XSetWindowAttributes s={.override_redirect=1,.event_mask=ExposureMask|ButtonPressMask|ButtonReleaseMask|PointerMotionMask};
      v->f=XCreateWindow(D,root,v->lx,v->ly,a[2],a[3]+bh,0,CopyFromParent,InputOutput,0,CWOverrideRedirect|CWEventMask,&s);
      v->c=XCreateSimpleWindow(D,v->f,0,bh,a[2],a[3],0,0,0xffffff);XSelectInput(D,v->c,ExposureMask|ButtonPressMask|ButtonReleaseMask|PointerMotionMask|KeyPressMask|KeyReleaseMask);}
    if(v->w!=a[2]||v->h!=a[3]){Pixmap q=XCreatePixmap(D,root,a[2],a[3],24);XSetForeground(D,gc,0xffffff);XFillRectangle(D,q,gc,0,0,a[2],a[3]);if(v->p)XFreePixmap(D,v->p);v->p=q;v->w=a[2];v->h=a[3];XResizeWindow(D,v->f,v->w,v->h+bh);XResizeWindow(D,v->c,v->w,v->h);}
    v->rx=a[0];v->ry=a[1];if(nu){XMapWindow(D,v->c);XMapRaised(D,v->f);if(!v->ovr){XSync(D,0);XSetInputFocus(D,v->c,RevertToPointerRoot,CurrentTime);}}bar(v);}
  else if(t=='P'&&v&&n>16){int32_t a[4];memcpy(a,p,16);if(a[0]<0||a[1]<0||a[2]<1||a[3]<1||a[0]+a[2]>v->w||a[1]+a[3]>v->h)return;uLongf l=(size_t)a[2]*a[3]*4,want=l;char*b=malloc(l);
    if(uncompress((uint8_t*)b,&l,p+16,n-16)==Z_OK&&l==want){XImage*im=XCreateImage(D,DefaultVisual(D,0),24,ZPixmap,0,b,a[2],a[3],32,0);XPutImage(D,v->p,gc,im,0,0,a[0],a[1],a[2],a[3]);XCopyArea(D,v->p,v->c,gc,a[0],a[1],a[2],a[3],a[0],a[1]);XDestroyImage(im);}else free(b);}
  else if(t=='D'&&v)kill_(v);
  else if(t=='L'){for(int i=nv-1;i>=0;i--){int k=0;for(uint32_t j=0;j+4<=n;j+=4){uint32_t q;memcpy(&q,p+j,4);k|=q==vs[i].id;}if(!k)kill_(vs+i);}}
  else if(t=='O'){off=id;for(int i=0;i<nv;i++)bar(vs+i);}}
int main(){D=XOpenDisplay(0);if(!D)return 2;XSetErrorHandler(xerr);root=DefaultRootWindow(D);gc=XCreateGC(D,root,0,0);fn=XLoadQueryFont(D,"9x15bold");if(!fn)fn=XLoadQueryFont(D,"fixed");if(fn)XSetFont(D,gc,fn->fid);XSetGraphicsExposures(D,gc,0);
  struct pollfd f[2]={{ConnectionNumber(D),POLLIN,0},{0,POLLIN,0}};V*drag=0;int gx=0,gy=0;
  for(;;){while(XPending(D)){XEvent e;XNextEvent(D,&e);V*v=bywin(e.xany.window);if(!v)continue;int title=e.xany.window==v->f&&!v->ovr;
      if(e.type==Expose){if(title)bar(v);else XCopyArea(D,v->p,v->c,gc,0,0,v->w,v->h,0,0);}
      else if(e.type==ButtonPress&&title){if(e.xbutton.x>v->w-28)msg('C',v->id,0,0);else{drag=v;gx=e.xbutton.x;gy=e.xbutton.y;XRaiseWindow(D,v->f);}}
      else if(e.type==ButtonRelease&&drag)drag=0;
      else if(e.type==MotionNotify&&drag){drag->lx=e.xmotion.x_root-gx;drag->ly=e.xmotion.y_root-gy;XMoveWindow(D,drag->f,drag->lx,drag->ly);}
      else if(e.type==ButtonPress||e.type==ButtonRelease){if(!v->ovr&&e.type==ButtonPress){dx=v->lx-v->rx;dy=v->ly+TB-v->ry;XRaiseWindow(D,v->f);XSetInputFocus(D,v->c,RevertToPointerRoot,CurrentTime);}int32_t a[4]={e.xbutton.button,e.type==ButtonPress,e.xbutton.x,e.xbutton.y};msg('B',v->id,a,16);}
      else if(e.type==MotionNotify){int32_t a[2]={e.xmotion.x,e.xmotion.y};msg('M',v->id,a,8);}
      else if(e.type==KeyPress||e.type==KeyRelease){int32_t a[2]={XLookupKeysym(&e.xkey,0),e.type==KeyPress};msg('K',v->id,a,8);}}
    XFlush(D);poll(f,2,1000);if(f[1].revents){pump(on);XFlush(D);}}}
