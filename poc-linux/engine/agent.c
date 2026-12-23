// Session agent: runs INSIDE one user's session. Enumerates its top-level windows,
// captures each window separately (never the desktop), and injects input per window.
#include "common.h"
typedef XID Damage;
typedef struct{int type;unsigned long serial;Bool send_event;Display*display;Drawable drawable;Damage damage;int level;Bool more;Time ts;XRectangle a,g;}DamageEv;
extern void XCompositeRedirectSubwindows(Display*,Window,int);extern Pixmap XCompositeNameWindowPixmap(Display*,Window);
extern Bool XCompositeQueryExtension(Display*,int*,int*);extern Bool XDamageQueryExtension(Display*,int*,int*);
extern Damage XDamageCreate(Display*,Drawable,int);extern void XDamageSubtract(Display*,Damage,XID,XID);
extern int XTestFakeMotionEvent(Display*,int,int,int,unsigned long);extern int XTestFakeButtonEvent(Display*,unsigned,Bool,unsigned long);extern int XTestFakeKeyEvent(Display*,unsigned,Bool,unsigned long);
typedef struct{Window id;int x,y,w,h,ovr,dirty;Damage d;uint32_t*prev;char title[256];}W;
static W ws[256];static int nw;static Display*D;static Window root;static Atom aProt,aDel,aFocus,aName,aUtf;
static W*find(Window w){for(int i=0;i<nw;i++)if(ws[i].id==w)return ws+i;return 0;}
static void title(W*w){Atom t;int f;unsigned long n,l;uint8_t*p=0;w->title[0]=0;
  if(!XGetWindowProperty(D,w->id,aName,0,60,0,aUtf,&t,&f,&n,&l,&p)&&p&&n)snprintf(w->title,256,"%s",p);
  else{char*s=0;if(XFetchName(D,w->id,&s)&&s){snprintf(w->title,256,"%s",s);XFree(s);}}if(p)XFree(p);}
static void announce(W*w){int32_t b[5]={w->x,w->y,w->w,w->h,w->ovr};uint8_t o[300];memcpy(o,b,20);size_t n=strlen(w->title);memcpy(o+20,w->title,n);msg('N',w->id,o,20+n);}
static int hasProt(Window w,Atom a){Atom*p;int n,r=0;if(XGetWMProtocols(D,w,&p,&n)){for(int i=0;i<n;i++)r|=p[i]==a;XFree(p);}return r;}
static void prot(Window w,Atom a){XEvent e={0};e.xclient.type=ClientMessage;e.xclient.window=w;e.xclient.message_type=aProt;e.xclient.format=32;e.xclient.data.l[0]=a;e.xclient.data.l[1]=CurrentTime;XSendEvent(D,w,0,0,&e);}
static Window foc;
static void focus(Window w){Window c;int rv;XGetInputFocus(D,&c,&rv);if(foc==w&&c!=None&&c!=PointerRoot&&c!=root)return;foc=w;XRaiseWindow(D,w);XSetInputFocus(D,w,RevertToPointerRoot,CurrentTime);if(hasProt(w,aFocus))prot(w,aFocus);}
// ICCCM/EWMH duties a program expects from its window manager when a window is mapped
static void manage(Window w){long st[2]={1,0},ex[4]={0,0,0,0};Atom a=XInternAtom(D,"WM_STATE",0),x=XInternAtom(D,"_NET_FRAME_EXTENTS",0);
  XChangeProperty(D,w,x,XA_CARDINAL,32,0,(uint8_t*)ex,4);XMapWindow(D,w);XChangeProperty(D,w,a,a,32,0,(uint8_t*)st,2);
  XWindowAttributes g;if(XGetWindowAttributes(D,w,&g)){XEvent e={0};e.xconfigure=(XConfigureEvent){.type=ConfigureNotify,.event=w,.window=w,.x=g.x,.y=g.y,.width=g.width,.height=g.height};XSendEvent(D,w,0,StructureNotifyMask,&e);}}
static void add(Window id){if(find(id)||nw==256)return;XWindowAttributes a;if(!XGetWindowAttributes(D,id,&a)||a.class==InputOnly||a.map_state!=IsViewable||a.width<4||a.height<4)return;
  W*w=ws+nw++;memset(w,0,sizeof*w);w->id=id;w->x=a.x;w->y=a.y;w->w=a.width;w->h=a.height;w->ovr=a.override_redirect;w->dirty=1;
  XSelectInput(D,id,PropertyChangeMask);w->d=XDamageCreate(D,id,3);title(w);announce(w);if(!w->ovr)focus(id);}
static void del(Window id){W*w=find(id);if(!w)return;msg('D',id,0,0);if(foc==id){foc=0;for(int i=nw-1;i>=0;i--)if(ws[i].id!=id&&!ws[i].ovr){focus(ws[i].id);break;}}free(w->prev);*w=ws[--nw];}
static uint8_t*zb;static uint32_t*tmp;static size_t zcap;
static void grab(W*w){w->dirty=0;Pixmap p=XCompositeNameWindowPixmap(D,w->id);XImage*im=p?XGetImage(D,p,0,0,w->w,w->h,AllPlanes,ZPixmap):0;if(p)XFreePixmap(D,p);if(!im)return;
  int full=!w->prev;if(full)w->prev=calloc(w->w*w->h,4);size_t need=(size_t)w->w*64*4;if(compressBound(need)+16>zcap){zcap=compressBound(need)+16;zb=realloc(zb,zcap);tmp=realloc(tmp,need);}
  for(int by=0;by<w->h;by+=64){int bh=w->h-by<64?w->h-by:64,x0=w->w,x1=-1;   // changed columns inside each 64px band
    for(int y=by;y<by+bh;y++){uint32_t*s=(uint32_t*)(im->data+y*im->bytes_per_line),*q=w->prev+y*w->w;
      if(full){x0=0;x1=w->w-1;}else if(memcmp(s,q,w->w*4)){int a=0,b=w->w-1;while(s[a]==q[a])a++;while(s[b]==q[b])b--;if(a<x0)x0=a;if(b>x1)x1=b;}memcpy(q,s,w->w*4);}
    if(x1<0)continue;
    int rw=x1-x0+1;for(int y=0;y<bh;y++)memcpy(tmp+y*rw,w->prev+(by+y)*w->w+x0,rw*4);
    uLongf zn=zcap-16;compress2(zb+16,&zn,(uint8_t*)tmp,(size_t)rw*bh*4,1);int32_t h[4]={x0,by,rw,bh};memcpy(zb,h,16);msg('P',w->id,zb,16+zn);}
  XDestroyImage(im);}
static void on(char t,uint32_t win,uint8_t*p,uint32_t n){int32_t a[4]={0};memcpy(a,p,n<16?n:16);W*w=find(win);
  if(t=='R'){uint32_t ids[256];for(int i=0;i<nw;i++)ids[i]=ws[i].id;msg('L',0,ids,nw*4);for(int i=0;i<nw;i++){free(ws[i].prev);ws[i].prev=0;ws[i].dirty=1;announce(ws+i);}return;}
  if(!w)return; // a client can only address windows of its own session
  if(t=='M')XTestFakeMotionEvent(D,-1,w->x+a[0],w->y+a[1],0);
  else if(t=='B'){if(a[1]&&!w->ovr)focus(w->id);XTestFakeMotionEvent(D,-1,w->x+a[2],w->y+a[3],0);XTestFakeButtonEvent(D,a[0],a[1],0);}
  else if(t=='K'){KeySym k=(uint32_t)a[0];KeyCode c=XKeysymToKeycode(D,k);
    if(!c||XKeycodeToKeysym(D,c,0)!=k){static int s;int lo,hi;XDisplayKeycodes(D,&lo,&hi);c=hi-(s++%8);KeySym m[2]={k,k};XChangeKeyboardMapping(D,c,2,m,1);XSync(D,0);usleep(30000);}
    XTestFakeKeyEvent(D,c,a[1],0);}
  else if(t=='F'&&!w->ovr)focus(w->id);
  else if(t=='C'){if(hasProt(w->id,aDel))prot(w->id,aDel);else XKillClient(D,w->id);}}
int main(){D=XOpenDisplay(0);if(!D)return 2;XSetErrorHandler(xerr);root=DefaultRootWindow(D);int e,r,de;
  if(!XCompositeQueryExtension(D,&e,&r)||!XDamageQueryExtension(D,&de,&r))return 4;
  aProt=XInternAtom(D,"WM_PROTOCOLS",0);aDel=XInternAtom(D,"WM_DELETE_WINDOW",0);aFocus=XInternAtom(D,"WM_TAKE_FOCUS",0);aName=XInternAtom(D,"_NET_WM_NAME",0);aUtf=XInternAtom(D,"UTF8_STRING",0);
  Window c=XCreateSimpleWindow(D,root,-9,-9,1,1,0,0,0);Atom ck=XInternAtom(D,"_NET_SUPPORTING_WM_CHECK",0);
  XChangeProperty(D,root,ck,XA_WINDOW,32,0,(uint8_t*)&c,1);XChangeProperty(D,c,ck,XA_WINDOW,32,0,(uint8_t*)&c,1);XChangeProperty(D,c,aName,aUtf,8,0,(uint8_t*)"LG3D",4);
  XSelectInput(D,root,SubstructureRedirectMask|SubstructureNotifyMask);XCompositeRedirectSubwindows(D,root,0);XSync(D,0);msg('S',0,0,0);
  struct pollfd f[2]={{ConnectionNumber(D),POLLIN,0},{0,POLLIN,0}};
  for(;;){while(XPending(D)){XEvent v;XNextEvent(D,&v);W*w;
      if(v.type==de){w=find(((DamageEv*)&v)->drawable);if(w){XDamageSubtract(D,w->d,None,None);w->dirty=1;}}
      else if(v.type==MapRequest)manage(v.xmaprequest.window);
      else if(v.type==ConfigureRequest){XConfigureRequestEvent*q=&v.xconfigurerequest;XWindowChanges g={q->x,q->y,q->width,q->height,0,q->above,q->detail};XConfigureWindow(D,q->window,q->value_mask&~(CWSibling|CWBorderWidth),&g);}
      else if(v.type==MapNotify)add(v.xmap.window);else if(v.type==UnmapNotify)del(v.xunmap.window);else if(v.type==DestroyNotify)del(v.xdestroywindow.window);
      else if(v.type==ConfigureNotify&&(w=find(v.xconfigure.window))){XConfigureEvent*q=&v.xconfigure;if(q->width!=w->w||q->height!=w->h){free(w->prev);w->prev=0;w->dirty=1;}w->x=q->x;w->y=q->y;w->w=q->width;w->h=q->height;announce(w);}
      else if(v.type==PropertyNotify&&v.xproperty.atom==aName&&(w=find(v.xproperty.window))){title(w);announce(w);}
    }
    for(int i=0;i<nw;i++)if(ws[i].dirty)grab(ws+i);
    XFlush(D);poll(f,2,XPending(D)?0:1000);if(f[1].revents){pump(on);XFlush(D);}usleep(15000);}}
