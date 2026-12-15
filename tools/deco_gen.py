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
    c=Canvas()
    m=c.mask(); d=ImageDraw.Draw(m)
    t=8*S
    d.rectangle([0,10*S,W,10*S+t],fill=255); d.rectangle([0,H-10*S-t,W,H-10*S],fill=255)
    g=12*S; n=9
    side=n*g
    U=128*S
    top=(H-side)/2
    dirs=[(0,-1),(1,0),(0,1),(-1,0)]
    seq=[n,n,n,n-2,n-2,n-4,n-4,n-6,n-6]
    for u in range(0,W,U):
        x0=u+(U-side)/2
        cx,cy=0,n; pts=[(0,n)]; di=0
        for ln in seq:
            if ln<=0: break
            dx,dy=dirs[di%4]; cx+=dx*ln; cy+=dy*ln; pts.append((cx,cy)); di+=1
        P=[(x0+g/2+px*(side-g)/n, top+g/2+py*(side-g)/n) for px,py in pts]
        yb=P[0][1]
        def draw(dx):
            d.line([(x0+dx-(U-side)-g/2,yb),(P[0][0]+dx,yb)],fill=255,width=g)
            d.line([(p[0]+dx,p[1]) for p in P],fill=255,width=g)
            for p in P: d.rectangle([p[0]+dx-g/2,p[1]-g/2,p[0]+dx+g/2,p[1]+g/2],fill=255)
        wrapdraw(draw)
    c.put(m,1)
    return c

def bubble():
    c=Canvas(); random.seed(7)
    placed=[]; tries=0
    while len(placed)<60 and tries<6000:
        tries+=1
        r=random.choice([7,9,12,15,20,26,34])*S
        x=random.random()*W; y=r+random.random()*(H-2*r)
        ok=all(math.hypot(x-px-dx,y-py)>=r+pr+6*S for (px,py,pr) in placed for dx in (-W,0,W))
        if ok: placed.append((x,y,r))
    m=c.mask(); d=ImageDraw.Draw(m)
    for x,y,r in placed:
        wrapdraw(lambda dx: d.ellipse([x+dx-r,y-r,x+dx+r,y+r],fill=255))
    c.put(m,3)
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
    n=8
    def stroke(x0,y0,y1,wmax,bend,ph):
        L=[];R=[]
        for j in range(31):
            t=j/30; y=y0+(y1-y0)*t
            x=x0+bend*math.sin(t*math.pi*1.2+ph)+6*S*math.sin(t*9+ph)
            w=wmax*math.sin(math.pi*t)**0.7
            L.append((x-w,y)); R.append((x+w,y))
        return L+R[::-1]
    for i in range(n):
        x0=(i+0.5)*W/n+(random.random()-0.5)*20*S
        wmax=(9+random.random()*8)*S; bend=(random.random()-0.5)*40*S; ph=random.random()*6
        y0=-20*S+random.random()*40*S; y1=H+20*S-random.random()*60*S
        polys=[stroke(x0,y0,y1,wmax,bend,ph)]
        fy=y0+(y1-y0)*(0.3+random.random()*0.4)
        polys.append(stroke(x0+14*S,fy,fy+(70+random.random()*60)*S,wmax*0.6,bend*0.5,ph+1))
        if random.random()<0.3:
            fy=y0+(y1-y0)*random.random()*0.3
            polys.append(stroke(x0-16*S,fy,fy+(50+random.random()*50)*S,wmax*0.5,bend*0.4,ph+2))
        for P in polys:
            wrapdraw(lambda dx: d.polygon([(px+dx,py) for px,py in P],fill=255))
    c.put(m,2)
    return c

def leopard():
    c=Canvas(); random.seed(5)
    pts=[]; nx,ny=6,2
    for gx in range(nx):
        for gy in range(ny):
            pts.append(((gx+0.5+(gy%2)*0.5+(random.random()-0.5)*0.35)*W/nx,(gy+0.5+(random.random()-0.5)*0.3)*H/ny))
    m1=c.mask(); d1=ImageDraw.Draw(m1); m2=c.mask(); d2=ImageDraw.Draw(m2)
    for x,y in pts:
        rx=(30+random.random()*10)*S; ry=rx*(0.7+random.random()*0.2)
        segs=random.randint(3,4); start=random.random()*6.28
        arcs=[]
        for j in range(segs):
            a0=start+j*2*math.pi/segs+0.25; a1=a0+2*math.pi/segs-0.5-random.random()*0.3
            arcs.append((a0,a1,(9+random.random()*5)*S))
        def f(dx):
            d1.ellipse([x+dx-rx*0.85,y-ry*0.85,x+dx+rx*0.85,y+ry*0.85],fill=255)
            for a0,a1,wd in arcs:
                P=[];Q=[]
                for k in range(13):
                    a=a0+(a1-a0)*k/12; ww=wd*(0.5+0.5*math.sin(math.pi*k/12))
                    P.append((x+dx+math.cos(a)*(rx+ww/2), y+math.sin(a)*(ry+ww/2)))
                    Q.append((x+dx+math.cos(a)*(rx-ww/2), y+math.sin(a)*(ry-ww/2)))
                d2.polygon(P+Q[::-1],fill=255)
        for dx in (-W,0,W): f(dx)
    for i in range(40):
        x=random.random()*W; y=random.random()*H; r=random.choice([3,4,5])*S
        wrapdraw(lambda dx: d2.ellipse([x+dx-r*1.2,y-r,x+dx+r*1.2,y+r],fill=255))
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
    c=Canvas(); random.seed(13)
    yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
    seeds=[]; nx,ny=12,4
    for gx in range(nx):
        for gy in range(ny):
            seeds.append(((gx+0.5+(random.random()-0.5)*0.6)*W/nx,(gy+0.5+(random.random()-0.5)*0.5)*H/ny))
    d1=np.full((H,W),1e9,np.float32); d2=np.full((H,W),1e9,np.float32); idx=np.zeros((H,W),np.int32)
    for k,(sx,sy) in enumerate(seeds):
        for dx in (-W,0,W):
            dd=np.sqrt((xx-sx-dx)**2+((yy-sy)*1.3)**2)
            closer=dd<d1
            d2=np.where(closer,d1,np.minimum(d2,dd)); idx=np.where(closer,k,idx); d1=np.minimum(d1,dd)
    edge=d2-d1
    chosen=[k for k in range(len(seeds)) if random.random()<0.55]
    patch=np.isin(idx,chosen).astype(np.float32)
    inner=np.clip((edge-9*S)/(3*S),0,1)
    rim=patch*np.clip((edge-3*S)/(2*S),0,1)*(1-inner)
    c.put(smooth_mask(patch*inner),1)
    c.put(smooth_mask(rim),2)
    sc=14*S
    u=xx/sc+yy/sc; v=xx/sc-yy/sc
    fu=np.abs(u-np.round(u)); fv=np.abs(v-np.round(v))
    lines=np.clip(1-np.minimum(fu,fv)*sc/(1.6*S),0,1)
    c.put(smooth_mask(lines),2,0.5)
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
