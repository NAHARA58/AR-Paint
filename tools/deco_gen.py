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
def paisley_motif(L, seed):
    # 1つのペイズリー（白い飾りの重み）を L×L の画像で作る。頭が下、しっぽが上で右に曲がる
    from scipy.ndimage import distance_transform_edt as edt
    rs=random.Random(seed)
    R=L*0.17; cx,cy=L*0.45,L*0.62
    def bez(p0,p1,p2,n=40):
        return [((1-t)**2*p0[0]+2*(1-t)*t*p1[0]+t*t*p2[0],(1-t)**2*p0[1]+2*(1-t)*t*p1[1]+t*t*p2[1]) for t in [i/n for i in range(n+1)]]
    tip=(cx+R*1.15,cy-R*2.35)
    P=[]
    for i in range(61):                       # 頭の丸（右から下を回って左へ）
        a=math.radians(-15+i*(195/60)); P.append((cx+R*math.cos(a),cy+R*math.sin(a)))
    P+=bez(P[-1],(cx-R*1.25,cy-R*1.6),tip)[1:]  # 左側からしっぽの先へ
    P+=bez(tip,(cx+R*0.95,cy-R*1.2),P[0])[1:-1]  # しっぽから右側へ戻る
    img=Image.new('L',(L,L),0); ImageDraw.Draw(img).polygon(P,fill=255)
    F=np.asarray(img)>127
    din=edt(F); dout=edt(~F)
    o=np.zeros((L,L),np.float32)
    def ring(a,b): return (F&(din>a)&(din<=b)).astype(np.float32)
    # 輪郭（白い線）と内側の線
    o=np.maximum(o,ring(0,2.6*S))
    o=np.maximum(o,ring(14*S,16*S))
    # 外側のスカラップ（小さな半円が並ぶふち）
    def resample(P,step):
        Q=[P[0]]; acc=0
        PP=P+[P[0]]
        for (x0,y0),(x1,y1) in zip(PP,PP[1:]):
            seg=math.hypot(x1-x0,y1-y0); t=step-acc
            while t<=seg:
                Q.append((x0+(x1-x0)*t/seg,y0+(y1-y0)*t/seg)); t+=step
            acc=(acc+seg)%step
        return Q
    sc=Image.new('L',(L,L),0); dsc=ImageDraw.Draw(sc)
    cut=Image.new('L',(L,L),0); dct=ImageDraw.Draw(cut)
    for x,y in resample(P,8.5*S):
        r1=5.2*S; r2=3.2*S
        dsc.ellipse([x-r1,y-r1,x+r1,y+r1],fill=255); dct.ellipse([x-r2,y-r2,x+r2,y+r2],fill=255)
    scal=(np.asarray(sc)>127)&~(np.asarray(cut)>127)&(dout>1.2*S)
    o=np.maximum(o,scal.astype(np.float32))
    # 輪郭と内側の線のあいだに点を並べる
    dots=Image.new('L',(L,L),0); dd=ImageDraw.Draw(dots)
    Pin=[]
    yy,xx=np.mgrid[0:L,0:L]
    band=(din>=7.6*S)&(din<8.4*S)
    ys,xs=np.nonzero(band)
    # 角度順に並べて等間隔に点を置く
    ang=np.arctan2(ys-cy+R*0.5,xs-cx)
    order=np.argsort(ang); last=None
    for k in order:
        x,y=xs[k],ys[k]
        if last is None or math.hypot(x-last[0],y-last[1])>=8*S:
            r=2.6*S; dd.ellipse([x-r,y-r,x+r,y+r],fill=255); last=(x,y)
    o=np.maximum(o,(np.asarray(dots)>127).astype(np.float32))
    # 中の模様：頭に花、しっぽへ向かって葉のついた茎
    inner=Image.new('L',(L,L),0); di=ImageDraw.Draw(inner)
    fx,fy=cx-R*0.05,cy+R*0.12
    pr=R*0.30
    for j in range(8):
        a=j*math.pi/4+0.2
        px,py=fx+math.cos(a)*pr*0.9,fy+math.sin(a)*pr*0.9
        pts=[]
        for t in range(24):
            u=t/23*2*math.pi
            ex,ey=math.cos(u)*pr*0.62,math.sin(u)*pr*0.26
            pts.append((px+ex*math.cos(a)-ey*math.sin(a),py+ex*math.sin(a)+ey*math.cos(a)))
        di.polygon(pts,fill=255)
    hole=R*0.13; di.ellipse([fx-hole,fy-hole,fx+hole,fy+hole],fill=0)
    di.ellipse([fx-hole*0.55,fy-hole*0.55,fx+hole*0.55,fy+hole*0.55],fill=255)
    stem=bez((fx,fy-pr*1.25),(cx-R*0.35,cy-R*1.2),(tip[0]-R*0.55,tip[1]+R*0.75),30)
    di.line(stem,fill=255,width=int(2.4*S))
    for k in range(3,30,5):
        x,y=stem[k]; x2,y2=stem[min(k+1,30)]
        a=math.atan2(y2-y,x2-x)
        for side in (-1,1):
            la=a+side*0.95; ll=R*0.34*(1-k/40)
            mx,my=x+math.cos(la)*ll*0.55,y+math.sin(la)*ll*0.55
            pts=[]
            for t in range(20):
                u=t/19*2*math.pi
                ex,ey=math.cos(u)*ll*0.5,math.sin(u)*ll*0.17
                pts.append((mx+ex*math.cos(la)-ey*math.sin(la),my+ex*math.sin(la)+ey*math.cos(la)))
            di.polygon(pts,fill=255)
    inn=(np.asarray(inner)>127)&(din>17*S)
    o=np.maximum(o,inn.astype(np.float32))
    return Image.fromarray((o*255).astype(np.uint8),'L')
def paisley():
    # ペイズリー（バンダナ風）：白いスカラップのふち・点の列・内側の線・花と葉。大きめに互い違いに並べる
    c=Canvas(); random.seed(3)
    m=c.mask()
    L=int(310*S)
    # 帯の幅に1つ丸ごと入るよう、すべて帯の真ん中に置く（3つを互い違いの向きで）
    spots=[(W/6, 10, False), (W/2, 188, True), (5*W/6, -10, False)]
    for k,(x,a,fl) in enumerate(spots):
        mot=paisley_motif(L,k*7+1)
        if fl: mot=mot.transpose(Image.FLIP_LEFT_RIGHT)
        mot=mot.rotate(a,resample=Image.BICUBIC,expand=False)
        bb=mot.getbbox()                       # 模様の中心を帯の中心にそろえる
        ox=x-(bb[0]+bb[2])/2; oy=H/2-(bb[1]+bb[3])/2
        for dx in (-W,0,W):
            m.paste(255,(int(ox+dx),int(oy)),mot)
    d=ImageDraw.Draw(m)
    # すき間の小さな花と丸
    # 小さな花と丸：ペイズリーにかからない場所にランダムに置く（横方向はつなぎ目なし）
    from scipy.ndimage import distance_transform_edt as edt
    occ=np.asarray(m)>40
    occ3=np.concatenate([occ,occ,occ],1)
    free=edt(~occ3)[:,W:2*W]                  # ペイズリーからの距離
    rs=random.Random(9); small=[]; tries=0
    while len(small)<16 and tries<5000:
        tries+=1
        x=rs.random()*W; y=rs.uniform(12*S,H-12*S)
        k=rs.choice('ccf' if len(small)%2 else 'ffc')
        rr=(10 if k=='c' else 9)*S
        if free[int(y),int(x)]<rr+5*S: continue
        if any(min(abs(x-px),W-abs(x-px))**2+(y-py)**2<(rr+pr+6*S)**2 for px,py,pr,_ in small): continue
        small.append((x,y,rr,k))
    small=[(x/S,y/S,k) for x,y,_,k in small]
    for (x,y,k) in small:
        x*=S;y*=S
        def draw(dx):
            if k=='f':
                for j in range(6):
                    a=j*math.pi/3; px,py=x+dx+math.cos(a)*5*S,y+math.sin(a)*5*S
                    d.ellipse([px-3.2*S,py-3.2*S,px+3.2*S,py+3.2*S],fill=255)
                d.ellipse([x+dx-2*S,y-2*S,x+dx+2*S,y+2*S],fill=0)
            else:
                d.ellipse([x+dx-9*S,y-9*S,x+dx+9*S,y+9*S],fill=255)
                d.ellipse([x+dx-6.5*S,y-6.5*S,x+dx+6.5*S,y+6.5*S],fill=0)
                d.ellipse([x+dx-4*S,y-4*S,x+dx+4*S,y+4*S],fill=255)
        draw(-W);draw(0);draw(W)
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
    # 雷文：2つの四角いうず巻きを逆向きにつないだS字を連続させる
    c=Canvas()
    m=c.mask(); d=ImageDraw.Draw(m)
    t=6*S
    d.rectangle([0,16*S,W,16*S+t],fill=255); d.rectangle([0,H-16*S-t,W,H-16*S],fill=255)
    n=11                       # うず巻き1つは n×n マス（線とすき間が同じ幅）
    pairs=2
    per=2*n+5                  # S字1組＋組の間のすき間（マス数）
    g=W/(pairs*per)
    side=n*g; top=(H-side)/2
    # うず巻きA：右下から外周を左→上→右→下…と内側へ
    pts=[(n-1,n-1)]; x,y=n-1,n-1
    dirs=[(-1,0),(0,-1),(1,0),(0,1)]
    seq=[n-1,n-1,n-1]; L=n-3
    while L>0: seq+=[L,L]; L-=2
    for i,ln in enumerate(seq):
        dx,dy=dirs[i%4]; x+=dx*ln; y+=dy*ln; pts.append((x,y))
    A=pts
    B=[(n-1-px,n-1-py) for px,py in A]          # 180°回転＝逆向きのうず巻き
    def seg(p,q,dx):
        x0=min(p[0],q[0]);x1=max(p[0],q[0]);y0=min(p[1],q[1]);y1=max(p[1],q[1])
        d.rectangle([x0+dx,y0,x1+dx+g-1,y1+g-1],fill=255)
    for k in range(pairs):
        ox=k*per*g+g          # 組の左端
        bx=ox+(n+3)*g         # うず巻きBの左端
        def cell(px,py,base): return (base+px*g, top+py*g)
        PA=[cell(px,py,ox) for px,py in A]
        PB=[cell(px,py,bx) for px,py in B]
        # つなぎ：Aの右下から右へ→上へ→Bの左上へ（S字の背骨）
        C=[cell(n-1,n-1,ox),cell(n+1,n-1,ox),cell(n+1,0,ox),cell(0,0,bx)]
        def draw(dx):
            for P in (PA,PB,C):
                for p,q in zip(P,P[1:]): seg(p,q,dx)
        wrapdraw(draw)
    c.put(m,1)
    return c

def bubble():
    # バブル・ドット：大小の白い水玉を、ほどよく詰めて不規則に
    c=Canvas(); random.seed(21)
    placed=[]; tries=0
    sizes=[44,38,32,27,22,18,14,11,8]
    for r0 in sizes:
        want={44:3,38:4,32:6,27:8,22:10,18:12,14:14,11:16,8:18}[r0]
        got=0; tries=0
        while got<want and tries<4000:
            tries+=1
            r=r0*S*(0.9+random.random()*0.2)
            x=random.random()*W; y=random.uniform(-r*0.3,H+r*0.3)
            if all(math.hypot(x-px-dx,y-py)>=r+pr+5*S for (px,py,pr) in placed for dx in (-W,0,W)):
                placed.append((x,y,r)); got+=1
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
    # トラ柄：黄色〜オレンジの地に、斜めに流れる細長い黒い縞（両端が細く、ところどころ二股）
    c=Canvas(); random.seed(17)
    n=fbm(90*S,71,2)
    c.put(smooth_mask(np.clip((n-0.42)/0.35,0,1)),3,0.9)      # 地の明るいところ
    m=c.mask(); d=ImageDraw.Draw(m)
    ang=math.radians(-28)
    ca,sa=math.cos(ang),math.sin(ang)
    def stripe(x0,y0,L,wmax,bend):
        Lp=[];Rp=[]
        for j in range(41):
            t=j/40; s=(t-0.5)*L
            off=bend*math.sin(t*math.pi)            # ゆるく曲げる
            w=wmax*(math.sin(math.pi*t)**0.9)*(0.75+0.25*math.sin(t*7+x0))
            px=x0+ca*s-sa*off; py=y0+sa*s+ca*off
            nx,ny=-sa,ca
            Lp.append((px+nx*w,py+ny*w)); Rp.append((px-nx*w,py-ny*w))
        return Lp+Rp[::-1]
    rows=7
    for i in range(30):
        x0=random.random()*W; y0=random.uniform(-0.15,1.15)*H
        L=(140+random.random()*150)*S; wmax=(4+random.random()*5)*S; bend=(random.random()-0.5)*30*S
        P=stripe(x0,y0,L,wmax,bend)
        wrapdraw(lambda dx: d.polygon([(px+dx,py) for px,py in P],fill=255))
        if random.random()<0.4:
            Q=stripe(x0+ca*L*0.25,y0+sa*L*0.25+12*S,L*0.45,wmax*0.6,bend*0.5)
            wrapdraw(lambda dx: d.polygon([(px+dx,py) for px,py in Q],fill=255))
    c.put(m,2)
    return c

def leopard():
    # ヒョウ柄：びっしり並んだロゼット（黒い「C」が2〜4個の切れた輪、中は少し濃い茶色）
    c=Canvas(); random.seed(5); shapes=[]
    # 不規則に並べる。ただし模様どうしはくっつかない（外側の半径の和＋すき間 以上離す）
    pts=[]; rads=[]; tries=0
    while tries<20000:
        tries+=1
        x=random.random()*W; y=random.uniform(0.06,0.94)*H
        rx=(21+random.random()*6)*S; ry=rx*(0.78+random.random()*0.2)
        R=rx*1.12+3*S
        ok=True
        for (px,py),(pr) in zip(pts,rads):
            for dx in (-W,0,W):
                if math.hypot(x-px-dx,y-py)<R+pr+4*S: ok=False; break
            if not ok: break
        if ok: pts.append((x,y)); rads.append(R); shapes.append((rx,ry))
    m1=c.mask(); d1=ImageDraw.Draw(m1); m2=c.mask(); d2=ImageDraw.Draw(m2)
    for (x,y),(rx,ry) in zip(pts,shapes):
        segs=random.choice([2,3,3,4]); start=random.random()*6.28
        blobr=[0.86+random.random()*0.16 for _ in range(24)]
        ph=random.random()*6
        arcs=[]
        for j in range(segs):
            span=2*math.pi/segs
            a0=start+j*span+0.22+random.random()*0.15; a1=a0+span-0.45-random.random()*0.25
            arcs.append((a0,a1,(8+random.random()*4)*S))
        def f(dx):
            d1.polygon([(x+dx+math.cos(t*0.2618)*rx*blobr[t], y+math.sin(t*0.2618)*ry*blobr[t]) for t in range(24)],fill=255)
            for a0,a1,wd in arcs:
                P=[];Q=[]
                for k in range(13):
                    a=a0+(a1-a0)*k/12; ww=wd*(0.35+0.65*math.sin(math.pi*k/12)**0.6)
                    wob=1+0.09*math.sin(a*3+ph)
                    P.append((x+dx+math.cos(a)*(rx*wob+ww*0.6), y+math.sin(a)*(ry*wob+ww*0.6)))
                    Q.append((x+dx+math.cos(a)*(rx*wob-ww*0.4), y+math.sin(a)*(ry*wob-ww*0.4)))
                d2.polygon(P+Q[::-1],fill=255)
        for dx in (-W,0,W): f(dx)
    dots=0; tries=0
    while dots<40 and tries<3000:
        tries+=1
        x=random.random()*W; y=random.random()*H; r=random.choice([3,4,5,6])*S
        # ロゼットにくっつかない場所だけ
        if min(math.hypot(x-px-dx,y-py)-pr for (px,py),pr in zip(pts,rads) for dx in (-W,0,W))<6*S: continue
        dots+=1
        wrapdraw(lambda dx: d2.ellipse([x+dx-r*1.3,y-r,x+dx+r*1.3,y+r],fill=255))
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
    # パイソン柄：ひし形に並んだ丸みのあるうろこ。うろこ1枚ずつ「地色／白／黒」を決めて
    # レンズ形の模様（中は地色、白いふち、太い黒い帯）と、黒い網目に白が散る外側を作る
    c=Canvas(); random.seed(11)
    yy,xx=np.mgrid[0:H,0:W].astype(np.float32)
    def fbmxy(X,Y,scale_px,seed,oct=3):
        tot=0; amp=1; sm=0
        for o in range(oct):
            per=int(round(W/scale_px))*(2**o); f=per/W
            tot=tot+amp*pnoise(X*f,Y*f,per,seed+o); sm+=amp; amp*=0.5
        return tot/sm
    # ---- うろこの格子（横長のひし形） ----
    N=56; a=W/N; b=a*0.70
    U=xx/a+yy/b; V=xx/a-yy/b
    iu=np.floor(U); iv=np.floor(V); fu=U-iu-0.5; fv=V-iv-0.5
    # うろこの中心
    XC=a*(iu+iv+1)/2; YC=b*(iu-iv)/2
    p=3.2
    r=(np.abs(fu)**p+np.abs(fv)**p)**(1/p)
    net=np.clip((r-0.40)/0.07,0,1)                    # うろこの間の細い線
    bulge=np.clip((r-0.18)/0.3,0,1)**2               # ふちほど少し暗く
    def h(seed):
        A=(iu.astype(np.int64)%(2*N)); B=(iv.astype(np.int64)%(2*N))
        z=(A*73856093 ^ B*19349663 ^ seed*83492791)&0xffffffff
        z=(z^(z>>13))*1274126177&0xffffffff
        return (((z^(z>>16))&0xffff)/65535.0).astype(np.float32)
    rnd=h(1); rnd2=h(2)
    # ---- 大きな模様：レンズ形を2段にずらして並べる ----
    def lensE(X,Y):
        wx=(fbmxy(X,Y,140*S,31,2)-0.5)*40*S; wy=(fbmxy(X,Y,140*S,37,2)-0.5)*30*S
        X=X+wx; Y=Y+wy
        nx,ny=4,2
        E=np.full(X.shape,1e9,np.float32); E2=E.copy()
        rx=0.56*W/nx; ry=0.42*H/ny
        rs=random.Random(5)
        for j in range(ny):
            for i in range(nx):
                px=(i+0.5*(j%2)+rs.uniform(-0.06,0.06))*W/nx
                py=(j+0.5+rs.uniform(-0.05,0.05))*H/ny
                k=rs.uniform(0.9,1.08)
                for ox in (-W,0,W):
                    for oy in (-H,0,H):
                        dx=(X-px-ox)/(rx*k); dy=(Y-py-oy)/(ry*k)
                        dy=dy*(1+1.1*np.abs(dx)**1.6)
                        dd=np.sqrt(dx*dx+dy*dy)
                        E2=np.minimum(E2,np.maximum(E,dd)); E=np.minimum(E,dd)
        # 2つのレンズが近いところは境目を作る（境目ほど E を大きく）
        return np.maximum(E, 1.3-(E2-E)*2.6)
    # うろこの中心と画素の両方で求めて混ぜる（境目がうろこ単位でギザギザ、たまに1枚の中で分かれる）
    Ec=lensE(XC,YC); Ep=lensE(xx,yy)
    E=0.75*Ec+0.25*Ep
    nb=fbmxy(XC,YC,26*S,61,2)                         # 外側の黒白の入り方
    nr=fbmxy(XC,YC,40*S,71,2)                         # 帯の太さのゆらぎ
    E=E+(rnd-0.5)*0.08
    gray =(E<0.78)
    white_rim=(E>=0.78)&(E<0.98)
    ring=0.26+0.26*nr
    black_ring=(E>=0.98)&(E<0.98+ring)
    outside=E>=0.98+ring
    out_black=outside&((nb+(rnd2-0.5)*0.3)>0.57)
    out_white=outside&(~out_black)
    # 地色の中にも白、白いふちにも黒、黒い帯にも白をぽつぽつ
    white = (white_rim&(rnd2>0.12)) | out_white | (gray&(rnd2>0.93)&(E>0.55)) | (black_ring&(rnd2>0.95))
    black = (black_ring&~(rnd2>0.95)) | out_black | (white_rim&(rnd2<=0.12))
    gray2 = gray&~white
    f=lambda m:m.astype(np.float32)
    shade=(rnd-0.5)*0.25
    c.put(smooth_mask(f(gray2)*np.clip(0.12+shade+0.2*np.clip((E-0.5)/0.3,0,1),0,1)),1)  # 地色に少しむら
    c.put(smooth_mask(f(white)),3)
    c.put(smooth_mask(f(black)),2)
    c.put(smooth_mask(bulge*(1-f(black))),2,0.22)
    c.put(smooth_mask(net),2,0.85)
    return c

def raimon_block():
    # ブロック用の雷文：枠線なしで、S字のうず巻きを上下2段に敷き詰める（上下左右につなげて貼れる）
    # 雷文：2つの四角いうず巻きを逆向きにつないだS字を連続させる
    c=Canvas()
    m=c.mask(); d=ImageDraw.Draw(m)
    n=11                       # うず巻き1つは n×n マス（線とすき間が同じ幅）
    pairs=2
    per=2*n+5                  # S字1組＋組の間のすき間（マス数）
    g=W/(pairs*per)
    side=n*g
    # うず巻きA：右下から外周を左→上→右→下…と内側へ
    pts=[(n-1,n-1)]; x,y=n-1,n-1
    dirs=[(-1,0),(0,-1),(1,0),(0,1)]
    seq=[n-1,n-1,n-1]; L=n-3
    while L>0: seq+=[L,L]; L-=2
    for i,ln in enumerate(seq):
        dx,dy=dirs[i%4]; x+=dx*ln; y+=dy*ln; pts.append((x,y))
    A=pts
    B=[(n-1-px,n-1-py) for px,py in A]          # 180°回転＝逆向きのうず巻き
    def seg(p,q,dx):
        x0=min(p[0],q[0]);x1=max(p[0],q[0]);y0=min(p[1],q[1]);y1=max(p[1],q[1])
        d.rectangle([x0+dx,y0,x1+dx+g-1,y1+g-1],fill=255)
    for row in range(2):
     top=row*H/2+(H/2-side)/2
     for k in range(pairs):
         ox=k*per*g+g          # 組の左端
         bx=ox+(n+3)*g         # うず巻きBの左端
         def cell(px,py,base): return (base+px*g, top+py*g)
         PA=[cell(px,py,ox) for px,py in A]
         PB=[cell(px,py,bx) for px,py in B]
         # つなぎ：Aの右下から右へ→上へ→Bの左上へ（S字の背骨）
         C=[cell(n-1,n-1,ox),cell(n+1,n-1,ox),cell(n+1,0,ox),cell(0,0,bx)]
         def draw(dx):
             for P in (PA,PB,C):
                 for p,q in zip(P,P[1:]): seg(p,q,dx)
         wrapdraw(draw)
    c.put(m,1)
    return c

pats={'raimon_block':raimon_block,'check':check,'stripe':stripe,'paisley':paisley,'camo':camo,'lace':lace,'raimon':raimon,'bubble':bubble,
      'zebra':zebra,'tiger':tiger,'leopard':leopard,'giraffe':giraffe,'cow':cow,'snake':snake}
import os
os.makedirs('/tmp/deco/out',exist_ok=True)
for k,f in pats.items():
    r=f()
    img=r if isinstance(r,Image.Image) else r.out()
    # 重みの合計が1を超えないようにそろえる（超えると色が飛んで点々が出る）
    a=np.asarray(img.convert('RGB')).astype(np.float32)
    if k=='lace':
        a[...,1]=np.minimum(a[...,1],255-a[...,0])      # レース：模様の下の網目は消す
    else:
        t=a.sum(-1,keepdims=True); a=np.where(t>255,a*255/np.maximum(t,1),a)
    img=Image.fromarray(np.clip(a+0.5,0,255).astype(np.uint8))
    img.save(f'/tmp/deco/out/{k}.png')
    print(k)
