import numpy as np, math, random, sys
from PIL import Image, ImageDraw, ImageFilter
S=2; W=512*S; H=256*S
def hsh(*a):
    h=hash(a)&0xffffffff
    return (h%100000)/100000.0
rng=None
class Canvas:
    def __init__(s): s.w=np.zeros((4,H,W),np.float32); s.w[0]=1
    def put(s,mask,k,alpha=1.0):
        m=np.asarray(mask,np.float32)/255.0*alpha
        s.w*= (1-m)[None]
        s.w[k]+=m
    def mask(s): return Image.new('L',(W,H),0)
    def out(s):
        rgb=np.stack([s.w[1],s.w[2],s.w[3]],-1)
        img=Image.fromarray(np.clip(rgb*255+0.5,0,255).astype(np.uint8),'RGB')
        return img.resize((W//S,H//S),Image.LANCZOS)
def wrapdraw(fn):
    for dx in (-W,0,W): fn(dx)
def pnoise(x,y,px,seed):
    # periodic value noise in x with period px (lattice units)
    x0=np.floor(x).astype(int); y0=np.floor(y).astype(int)
    fx=x-x0; fy=y-y0
    ux=fx*fx*(3-2*fx); uy=fy*fy*(3-2*fy)
    def v(xi,yi):
        xi=xi%px
        h=(xi*374761393+yi*668265263+seed*2147483647)&0xffffffff
        h=(h^(h>>13))*1274126177 &0xffffffff
        return (h&0xffff)/65535.0
    a=v(x0,y0)+(v(x0+1,y0)-v(x0,y0))*ux
    b=v(x0,y0+1)+(v(x0+1,y0+1)-v(x0,y0+1))*ux
    return a+(b-a)*uy
def fbm(scale_px, seed, oct=3):
    yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
    tot=0; amp=1; s=0
    for o in range(oct):
        per=int(W/scale_px)*(2**o)
        f=per/W
        tot+=amp*pnoise(xx*f,yy*f,per,seed+o); s+=amp; amp*=0.5
    return tot/s
def smooth_mask(cond_soft):
    return Image.fromarray(np.clip(cond_soft*255,0,255).astype(np.uint8),'L')

def check():
    c=Canvas()
    # gingham: tone1 = mid band, tone2 = dark crossing ; base = light? we define base=light white-ish
    p=64*S
    m=c.mask(); d=ImageDraw.Draw(m)
    for x in range(0,W,p): d.rectangle([x,0,x+p//2-1,H],fill=255)
    c.put(m,1,0.55)
    m=c.mask(); d=ImageDraw.Draw(m)
    for y in range(0,H,p): d.rectangle([0,y,W,y+p//2-1],fill=255)
    c.put(m,1,0.55)
    # thin lines
    m=c.mask(); d=ImageDraw.Draw(m)
    for x in range(0,W,p): d.rectangle([x+p//4-S,0,x+p//4+S,H],fill=255)
    for y in range(0,H,p): d.rectangle([0,y+p//4-S,W,y+p//4+S],fill=255)
    c.put(m,2,0.5)
    return c
def stripe():
    c=Canvas(); p=64*S
    m=c.mask(); d=ImageDraw.Draw(m)
    for x in range(-H-2*p,W+2*p,p):
        d.polygon([(x,0),(x+22*S,0),(x+22*S+H,H),(x+H,H)],fill=255)
    c.put(m,3)
    m=c.mask(); d=ImageDraw.Draw(m)
    for x in range(-H-2*p,W+2*p,p):
        x2=x+36*S
        d.polygon([(x2,0),(x2+6*S,0),(x2+6*S+H,H),(x2+H,H)],fill=255)
    c.put(m,2)
    return c
def teardrop(d,cx,cy,r,ang,fill):
    P=[]
    for i in range(90):
        t=i/89*2*math.pi
        x=math.cos(t); y=math.sin(t)*math.sin(t/2)**1.2
        # bend the tail upward
        y-= 0.55*max(0,x)**2.2
        x=x*1.15
        P.append((x*r,y*r))
    ca,sa=math.cos(ang),math.sin(ang)
    d.polygon([(cx+x*ca-y*sa, cy+x*sa+y*ca) for x,y in P],fill=fill)
def paisley():
    c=Canvas(); random.seed(3)
    m=c.mask(); d=ImageDraw.Draw(m)
    for i in range(120):
        x=random.random()*W; y=random.random()*H; r=random.choice([2,3])*S
        wrapdraw(lambda dx: d.ellipse([x+dx-r,y-r,x+dx+r,y+r],fill=255))
    c.put(m,3,0.6)
    spots=[(70,80,0.4),(200,170,2.6),(330,85,0.9),(450,170,3.4)]
    for (x,y,a) in spots:
        x*=S;y*=S
        for k,(rr,tone) in enumerate([(52,3),(42,1),(28,3),(12,2)]):
            m=c.mask(); d=ImageDraw.Draw(m)
            wrapdraw(lambda dx: teardrop(d,x+dx,y,rr*S,a,255))
            c.put(m,tone)
        m=c.mask(); d=ImageDraw.Draw(m)
        for j in range(14):
            t=j/14*2*math.pi; R=66*S
            px=x-14*S+math.cos(t)*R; py=y+math.sin(t)*R*0.7
            wrapdraw(lambda dx: d.ellipse([px+dx-3*S,py-3*S,px+dx+3*S,py+3*S],fill=255))
        c.put(m,3)
    return c
def camo():
    c=Canvas()
    for k,(sc,seed,th) in enumerate([(70,11,0.52),(55,23,0.56),(45,37,0.6)]):
        n=fbm(sc*S,seed,3)
        soft=np.clip((n-th)/0.02,0,1)
        c.put(smooth_mask(soft),[1,3,2][k])
    return c
def lace():
    # R=lace(white-ish), G=net lines, B=opacity
    c=Canvas()
    op=np.full((H,W),0.35,np.float32)
    # net
    m=c.mask(); d=ImageDraw.Draw(m); p=10*S
    for x in range(-H,W+H,p):
        d.line([(x,0),(x+H,H)],fill=255,width=S)
        d.line([(x,H),(x+H,0)],fill=255,width=S)
    c.put(m,2,0.8)
    lm=c.mask(); d=ImageDraw.Draw(lm)
    # scallops edges
    sp=32*S
    for x in range(0,W+sp,sp):
        d.ellipse([x-sp//2,-sp//2,x+sp//2,sp//2+6*S],fill=255)
        d.ellipse([x-sp//2,H-sp//2-6*S,x+sp//2,H+sp//2],fill=255)
    hole=c.mask(); dh=ImageDraw.Draw(hole)
    for x in range(0,W+sp,sp):
        dh.ellipse([x-5*S,10*S-5*S,x+5*S,10*S+5*S],fill=255)
        dh.ellipse([x-5*S,H-10*S-5*S,x+5*S,H-10*S+5*S],fill=255)
    # flowers
    for (fx,fy) in [(64,128),(192,128),(320,128),(448,128)]:
        fx*=S; fy*=S
        def fl(dx):
            for j in range(6):
                t=j/6*2*math.pi; R=22*S
                px=fx+dx+math.cos(t)*R; py=fy+math.sin(t)*R
                d.ellipse([px-13*S,py-13*S,px+13*S,py+13*S],fill=255)
            d.ellipse([fx+dx-12*S,fy-12*S,fx+dx+12*S,fy+12*S],fill=255)
        wrapdraw(fl)
        def flh(dx):
            for j in range(6):
                t=j/6*2*math.pi; R=24*S
                px=fx+dx+math.cos(t)*R; py=fy+math.sin(t)*R
                dh.ellipse([px-6*S,py-6*S,px+6*S,py+6*S],fill=255)
            dh.ellipse([fx+dx-5*S,fy-5*S,fx+dx+5*S,fy+5*S],fill=255)
        wrapdraw(flh)
        # vines between
        def vine(dx):
            d.arc([fx+dx+30*S,fy-40*S,fx+dx+98*S,fy+40*S],200,340,fill=255,width=4*S)
            for j in range(4):
                lx=fx+dx+40*S+j*15*S; ly=fy-30*S+ (j%2)*8*S
                d.ellipse([lx-5*S,ly-9*S,lx+5*S,ly+9*S],fill=255)
        wrapdraw(vine)
    la=np.asarray(lm,np.float32)/255*(1-np.asarray(hole,np.float32)/255)
    c.put(smooth_mask(la),1)
    op=np.maximum(op,la*0.98)
    op=np.maximum(op,c.w[2]*0.75)
    c.w[3]=0
    rgb=np.stack([c.w[1],c.w[2],op],-1)
    img=Image.fromarray(np.clip(rgb*255+0.5,0,255).astype(np.uint8),'RGB').resize((W//S,H//S),Image.LANCZOS)
    return img
def raimon():
    c=Canvas()  # base=white, tone1 = pattern color
    m=c.mask(); d=ImageDraw.Draw(m)
    t=10*S
    d.rectangle([0,14*S,W,14*S+t],fill=255); d.rectangle([0,H-14*S-t,W,H-14*S],fill=255)
    g=16*S; top=(128-48)*S
    # square spiral in 8x8 grid (unit 128px wide)
    spiral=[(4,4),(5,4),(5,5),(3,5),(3,3),(6,3),(6,6),(2,6),(2,2),(7,2)]
    lw=int(g*0.55)
    for u in range(0,W,128*S):
        pts=[(u+x*g, top+(y-1.6)*g) for x,y in spiral]
        # connect to bottom line and next unit
        pts=[(u+0*g, top+(6-1.6)*g+0)] + []  # placeholder
        P=[(u+x*g-0.5*g, top+(y-2)*g) for x,y in spiral]
        P=P+[(u+7*g-0.5*g, top+(8-2)*g),(u+8*g+1.5*g, top+(8-2)*g)]
        P=[(u+1.5*g, top+(8-2)*g),(u+1.5*g, top+(6-2)*g)] if False else P
        d.line(P,fill=255,width=lw,joint='curve')
        for p in P: d.rectangle([p[0]-lw//2,p[1]-lw//2,p[0]+lw//2,p[1]+lw//2],fill=255)
    c.put(m,1)
    return c
def bubble():
    c=Canvas(); random.seed(7)
    circles=[]
    for i in range(55):
        circles.append((random.random()*W, random.random()*H, random.choice([6,9,12,16,22,30])*S))
    m=c.mask(); d=ImageDraw.Draw(m); m2=c.mask(); d2=ImageDraw.Draw(m2); m3=c.mask(); d3=ImageDraw.Draw(m3)
    for x,y,r in circles:
        def f(dx):
            d.ellipse([x+dx-r,y-r,x+dx+r,y+r],fill=110)
            d2.ellipse([x+dx-r,y-r,x+dx+r,y+r],outline=255,width=max(2,r//7))
            hr=r*0.28; hx=x+dx-r*0.38; hy=y-r*0.38
            d3.ellipse([hx-hr,hy-hr,hx+hr,hy+hr],fill=255)
        wrapdraw(f)
    c.put(m,3); c.put(m2,3,0.85); c.put(m3,3)
    return c
def zebra():
    c=Canvas()  # base white, tone2 deep
    yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
    warp=fbm(60*S,5,3)*0.9+0.12*np.sin(yy/H*2*np.pi*1.5)
    k=7
    s=np.sin(2*np.pi*(xx/W*k + warp))
    thick=0.1+0.5*fbm(80*S,9,2)
    soft=np.clip((s-(thick-0.3))/0.08,0,1)
    c.put(smooth_mask(soft),2)
    return c
def tiger():
    c=Canvas(); random.seed(11)
    m=c.mask(); d=ImageDraw.Draw(m)
    n=14
    for i in range(n):
        x0=(i+random.random()*0.4)*W/n
        for side in (0,1):
            L=(0.3+random.random()*0.4)*H
            wdt=(8+random.random()*8)*S
            bend=(random.random()-0.5)*50*S
            pts_l=[];pts_r=[]
            for j in range(21):
                t=j/20
                y=t*L if side==0 else H-t*L
                x=x0+bend*t*t+ 10*S*math.sin(t*3+i)
                w=wdt*(1-t)**0.8
                pts_l.append((x-w,y)); pts_r.append((x+w,y))
            P=pts_l+pts_r[::-1]
            wrapdraw(lambda dx: d.polygon([(px+dx,py) for px,py in P],fill=255))
    c.put(m,2)
    return c
def leopard():
    c=Canvas(); random.seed(5)
    pts=[]
    for gx in range(8):
        for gy in range(3):
            pts.append(((gx+0.5+(random.random()-0.5)*0.6)*W/8,(gy+0.5+(random.random()-0.5)*0.5)*H/3))
    m1=c.mask(); d1=ImageDraw.Draw(m1); m2=c.mask(); d2=ImageDraw.Draw(m2)
    for x,y in pts:
        r=(18+random.random()*8)*S
        def f(dx):
            d1.ellipse([x+dx-r*0.75,y-r*0.65,x+dx+r*0.75,y+r*0.65],fill=255)
            k=random.randint(4,6); off=random.random()*6
            for j in range(k):
                a=off+j/k*2*math.pi+ (random.random()-0.5)*0.4
                bx=x+dx+math.cos(a)*r; by=y+math.sin(a)*r*0.85
                br=(6+random.random()*5)*S
                d2.ellipse([bx-br*1.3,by-br,bx+br*1.3,by+br],fill=255)
        st=random.getstate()
        for dx in (-W,0,W):
            random.setstate(st); f(dx)
    for i in range(30):
        x=random.random()*W; y=random.random()*H; r=random.choice([4,5,7])*S
        wrapdraw(lambda dx: d2.ellipse([x+dx-r,y-r,x+dx+r,y+r],fill=255))
    c.put(m1,1); c.put(m2,2)
    return c
def giraffe():
    c=Canvas(); random.seed(9)
    seeds=[]
    nx,ny=9,3
    for gx in range(nx):
        for gy in range(ny):
            seeds.append(((gx+0.5+(random.random()-0.5)*0.7)*W/nx,(gy+0.5+(random.random()-0.5)*0.7)*H/ny))
    yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
    d1=np.full((H,W),1e9,np.float32); d2=np.full((H,W),1e9,np.float32)
    for sx,sy in seeds:
        for dx in (-W,0,W):
            dd=np.sqrt((xx-sx-dx)**2+((yy-sy)*1.0)**2)
            nd2=np.where(dd<d1,d1,np.minimum(d2,dd)); d1=np.minimum(d1,dd); d2=nd2
    edge=d2-d1
    lw=9*S
    soft=np.clip((edge-lw)/(3*S),0,1)
    c.put(smooth_mask(soft),1)
    return c
def cow():
    c=Canvas()
    n=fbm(64*S,41,3)
    soft=np.clip((n-0.58)/0.015,0,1)
    c.put(smooth_mask(soft),2)
    return c
def snake():
    c=Canvas()
    sw,sh=40*S,26*S
    for row in range(-1,int(H/sh)+2):
        y=row*sh
        off=(row%2)*sw/2
        m=c.mask(); d=ImageDraw.Draw(m); mo=c.mask(); do=ImageDraw.Draw(mo)
        for col in range(-1,int(W/sw)+2):
            x=col*sw+off
            box=[x-sw*0.55,y-sh*0.9,x+sw*0.55,y+sh*0.9]
            do.ellipse(box,fill=255)
            d.ellipse([box[0]+3*S,box[1]+3*S,box[2]-3*S,box[3]-3*S],fill=255)
        c.put(mo,2)          # outline deep
        # gradient inner: dark at bottom to light top
        g=np.zeros((H,W),np.float32)
        yy=np.arange(H,dtype=np.float32)[:,None]
        rel=((yy-(y-sh*0.9))/(sh*1.8)).clip(0,1)
        inner=np.asarray(m,np.float32)/255
        c.put(smooth_mask(inner),0)
        c.put(smooth_mask(inner*rel*0.9),1)
        c.put(smooth_mask(inner*np.clip(0.5-rel,0,1)*1.2),3)
    return c

pats={'check':check,'stripe':stripe,'paisley':paisley,'camo':camo,'lace':lace,'raimon':raimon,'bubble':bubble,
      'zebra':zebra,'tiger':tiger,'leopard':leopard,'giraffe':giraffe,'cow':cow,'snake':snake}
import os
os.makedirs('/tmp/deco/out',exist_ok=True)
for k,f in pats.items():
    r=f()
    img=r if isinstance(r,Image.Image) else r.out()
    img.save(f'/tmp/deco/out/{k}.png')
    print(k)
