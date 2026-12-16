exec(open('gen.py').read().split('\npats=')[0])
from scipy import ndimage as ndi
REF=np.asarray(Image.open('/mnt/user-data/uploads/30d840e1-image.png').convert('L')).astype(np.float32)
def trace(x0,x1,y0,y1):
    # 参考画像の足跡をなぞる：肉球は輪郭そのまま、指は楕円をあてはめてきれいな形に
    crop=REF[y0:y1,x0:x1]; mask=crop<128
    lab,n=ndi.label(mask)
    parts=[]
    for i in range(1,n+1):
        ys,xs=np.nonzero(lab==i)
        if len(xs)<300: continue
        parts.append((len(xs),i,xs,ys))
    parts.sort(reverse=True)
    near=ndi.binary_dilation(lab==parts[0][1],iterations=2)
    pad=np.where(near,255-crop,0)/255.0        # 輪郭のなめらかさ（灰色）も残す
    toes=[]
    for _,i,xs,ys in parts[1:]:
        cx,cy=xs.mean(),ys.mean()
        cov=np.cov(np.vstack([xs-cx,ys-cy])); ev,evec=np.linalg.eigh(cov)
        ang=math.degrees(math.atan2(evec[1,1],evec[0,1]))
        toes.append((cx,cy,2*math.sqrt(ev[0]),2*math.sqrt(ev[1]),ang))
    return pad,toes,crop.shape
CATT=trace(55,262,138,326)
DOGT=trace(322,560,98,328)
def paw_img(L, T, rot=0):
    pad,toes,(h,w)=T
    s=max(h,w)
    SS=4; big=L*SS; k=big*0.62/s           # 参考画像 1px → big 上で k px
    ox=(big-w*k)/2; oy=(big-h*k)/2
    # 肉球：輪郭をなめらかに拡大
    pm=Image.fromarray((pad*255).astype(np.uint8)).resize((int(w*k),int(h*k)),Image.BICUBIC)
    pm=Image.fromarray(ndi.gaussian_filter(np.asarray(pm).astype(np.float32),k*0.6).astype(np.uint8))
    pm=Image.fromarray(((np.asarray(pm)>127)*255).astype(np.uint8))
    im=Image.new('L',(big,big),0); im.paste(pm,(int(ox),int(oy)))
    d=ImageDraw.Draw(im)
    for cx,cy,a,b,ang in toes:
        # 長い軸の向き ang、半径 b（長）・a（短）
        pts=[]
        ca,sa=math.cos(math.radians(ang)),math.sin(math.radians(ang))
        for j in range(64):
            t=j/64*2*math.pi; ex,ey=math.cos(t)*b,math.sin(t)*a
            pts.append((ox+(cx+ex*ca-ey*sa)*k, oy+(cy+ex*sa+ey*ca)*k))
        d.polygon(pts,fill=255)
    im=im.rotate(rot,resample=Image.BICUBIC)
    return im.resize((L,L),Image.LANCZOS)
def paws(T, L, n, spread):
    c=Canvas(); m=c.mask()
    for k in range(n):
        x=(k+0.5)*W/n
        y=H*(0.5-spread if k%2==0 else 0.5+spread)
        p=paw_img(L,T,-90+(6 if k%2==0 else -6))
        for dx in (-W,0,W):
            m.paste(255,(int(x-L/2+dx),int(y-L/2)),p)
    c.put(m,2)
    return c
if __name__=='__main__':
    paws(CATT,int(175*S),6,0.2).out().save('/tmp/deco/out/pawcat.png')
    paws(DOGT,int(190*S),4,0.2).out().save('/tmp/deco/out/pawdog.png')
    a=paw_img(400,CATT); b=paw_img(400,DOGT)
    o=Image.new('L',(820,400),0); o.paste(a,(0,0)); o.paste(b,(420,0)); Image.eval(o,lambda v:255-v).save('/tmp/deco/paw_shapes.png')
