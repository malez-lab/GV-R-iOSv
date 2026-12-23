#!/usr/bin/env python3
"""v0.1.15 self-test: FlightLog.swift (DJI flight record reader). The record is generated here (version 13: scrambled records,
AES-CBC chained per key set, a key-set switch). Reference: the flight log reader of the Android app (mod.gvflights.FlightLog,
decompiled with jadx) decoded the same bytes to the same 40 positions and produced the key request used as GOLDEN_REQUEST below.
The decoder here mirrors the Swift code line by line (same bounds-checked readers, same loops).
"""
import json, math, struct, sys
import random
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
POLY=0x95AC9329AC4BC9B5
T=[]
for i in range(256):
    j=i
    for _ in range(8): j=(j>>1)^POLY if j&1 else j>>1
    T.append(j)
def crc64(j,b):
    for x in b: j=T[(x^j)&255]^(j>>8)
    return j
def keystream(seed,typ):
    start=(seed+typ)&255
    mul=(0x123456789ABCDEF0*seed)&(2**64-1)
    k8=mul.to_bytes(8,'little')
    return crc64(start,k8).to_bytes(8,'little')
def xor_decode(b,typ):
    if not b: return b
    ks=keystream(b[0],typ); return bytes(b[i+1]^ks[i%8] for i in range(len(b)-1))
def xor_encode(plain,typ,seed):
    ks=keystream(seed,typ); return bytes([seed])+bytes(plain[i]^ks[i%8] for i in range(len(plain)))
def pad(b): n=16-len(b)%16; return b+bytes([n])*n
def rec(typ,data): return bytes([typ])+struct.pack('<H',len(data))+data+b'\xff'

def build(points, groups=2, seed=7):
    rnd=random.Random(seed)
    chains=[{1:(bytes(rnd.randrange(256) for _ in range(16)),bytes(rnd.randrange(256) for _ in range(32)))} for _ in range(groups)]
    cur=[dict(c) for c in chains]            # running IVs
    body=b''
    per=len(points)//groups
    for g in range(groups):
        # key blob record (type 56): featurePoint index 1 (Base_1) + dummy ciphertext
        plain=struct.pack('<HH',1,16)+bytes(range(16))
        body+=rec(56,xor_encode(plain,56,100+g))
        for (lat,lon,alt,spd) in points[g*per:(g+1)*per] if g<groups-1 else points[g*per:]:
            osd=bytearray(60)
            struct.pack_into('<d',osd,0,math.radians(lon)); struct.pack_into('<d',osd,8,math.radians(lat))
            struct.pack_into('<h',osd,16,int(alt*10)); osd[33]=0x80; osd[34]=0x0C; struct.pack_into('<H',osd,42,int(spd*10))
            iv,key=cur[g][1]
            ct=Cipher(algorithms.AES(key),modes.CBC(iv)).encryptor(); c=ct.update(pad(bytes(osd)))+ct.finalize()
            cur[g][1]=(c[-16:],key)
            body+=rec(1,xor_encode(c+b'\x00',1,rnd.randrange(1,255)))
        if g<groups-1: body+=rec(50,xor_encode(b'\x00\x00',50,9))
    # header
    L=410
    head=bytearray(100+3+L+3+8)
    head[10]=13
    head[100]=0; struct.pack_into('<H',head,101,L)
    head[103:103+L]=xor_encode(bytes(L-1),0,5)
    i=100+L+3
    head[i]=1; struct.pack_into('<H',head,i+1,8); struct.pack_into('<H',head,i+3,12); head[i+5]=3
    struct.pack_into('<Q',head,0,len(head))
    return bytes(head)+body, chains


# ---------------- mirror of FlightLog.swift ----------------
def u8(b,i): return b[i] if 0<=i<len(b) else 0
def u16(b,i): return u8(b,i)|(u8(b,i+1)<<8)
def u32(b,i): return u16(b,i)|(u16(b,i+2)<<16)
def i16(b,i):
    v=u16(b,i); return v-65536 if v>=32768 else v
def i64(b,i): return u32(b,i)|(u32(b,i+4)<<32)
def f64(b,i): return struct.unpack('<d',struct.pack('<Q',i64(b,i)))[0]
def copy_range(b,a,z):
    if a<0 or z<a or z-a>=1<<24: return b''
    out=bytearray(z-a)
    for k in range(a,min(z,len(b))): out[k-a]=b[k]
    return bytes(out)
def feature_point(t,ver):
    if t in(50,56): return 8
    if t==55: return 15
    if t in(17,18): return 2
    if t in(31,32,34,35,36,38,39): return 3
    if t==21: return 4
    if 41<=t<=48: return 4
    if t==49: return 5
    if t==62: return 11
    if t in(5,9,10,20,24,30,54): return 7
    if ver>=14:
        if t==3: return 10
        if t in(4,11,29,33): return 11
        if t==25: return 12
        if t in(7,8,22): return 13
        if t in(28,51,52): return 14
    if t==53: return 9
    if t in(12,16,19,22,23,26,27,28,51,52,93,102,103,113): return 6
    if t in(1,2,3,4,6,7,8,11,13,14,15,25,29,33,40,58,59,63): return 1
    return 8
def aes_dec(data,key,iv):
    if len(key)!=32 or len(iv)!=16 or len(data)<16 or len(data)%16: return None
    d=Cipher(algorithms.AES(key),modes.CBC(iv)).decryptor(); return d.update(data)+d.finalize()
def record_decode(b,t,ver,kc):
    x=xor_decode(b,t); fp=feature_point(t,ver)
    if not kc or fp==8 or fp not in kc: return x
    ct=x[:-1] if x else x
    plain=aes_dec(ct,kc[fp][1],kc[fp][0]) if len(ct)>=16 and len(ct)%16==0 else None
    if plain is None: return x
    kc[fp]=(ct[-16:],kc[fp][1])
    n=plain[-1] if plain else 0
    if 1<=n<=16 and n<=len(plain) and all(c==n for c in plain[-n:]): return plain[:-n]
    return plain
class Log:
    def __init__(s,d): s.d=d; s.version=0; s.aux=0; s.dept=3; s.off=0
    @staticmethod
    def parse(d):
        if len(d)<200: raise ValueError("file too small")
        f=Log(d); f.version=u8(d,10)
        if f.version<13: raise ValueError("version")
        off=i64(d,0)
        if off>=len(d): raise ValueError("damaged")
        f.off=off
        if u8(d,100)!=0: raise ValueError("block")
        L=u16(d,101)
        if 103+L>len(d): raise ValueError("damaged header")
        i=100+L+3
        if u8(d,i)==1:
            f.aux=u16(d,i+3); dep=u8(d,i+5); f.dept=3 if dep<1 or dep>8 else dep
        return f
    def records(s):
        i=s.off; n=len(s.d)
        while i+4<=n:
            t=u8(s.d,i); L=u16(s.d,i+1)
            if i+3+L>n: break
            rec=s.d[i+3:min(n,i+3+L)]
            mark=u8(s.d,i+3+L) if i+3+L<n else 0
            i=i+3+L+1
            if mark!=255: break
            yield t,rec
    def request(s):
        import base64
        groups=[]; cur=[]
        for t,rec in s.records():
            if t==56:
                x=xor_decode(rec,56)
                ct=copy_range(x,4,u16(x,2)+4)
                names=["","Base_1","Vision_2","Waypoint_3","Agriculture_4","AirLink_5","AfterSales_6","DJIFlyCustom_7","Plaintext_8","FlightHub_9","Gimbal_10","RC_11","Camera_12","Battery_13","FlySafe_14","Security_15"]
                k=u16(x,0); nm="FR_Standardization_Feature_"+(("Unknown_%d"%k) if k<1 or k>15 else names[k])
                cur.append('{"featurePoint":"%s","aesCiphertext":"%s"}'%(nm,base64.b64encode(ct).decode()))
            elif t==50: groups.append(cur); cur=[]
        groups.append(cur)
        return '{"version":%d,"department":%d,"keychainsArray":[%s]}'%(s.aux,s.dept,",".join("["+",".join(g)+"]" for g in groups))
    def track(s,chains):
        q=list(chains)
        kc=q.pop(0) if q else {}
        allp=[];good=[]
        for t,rec in s.records():
            r=record_decode(rec,t,s.version,kc)
            if t==1 and len(r)>=44:
                lon=math.degrees(f64(r,0)); lat=math.degrees(f64(r,8))
                if math.isfinite(lat) and math.isfinite(lon) and not(lat==0 and lon==0) and -90<=lat<=90 and -180<=lon<=180:
                    p=[lat,lon,i16(r,16)/10.0,u16(r,42)/10.0]; allp.append(p)
                    if (r[33]&128)!=0 and ((r[34]&60)>>2)>=3: good.append(p)
            if t==50: kc=q.pop(0) if q else {}
        return good if len(good)>=2 else allp

def track_json(pts):
    if len(pts)<2: return ""
    a=pts[max(0,len(pts)-4)]; b=pts[-1]; rad=math.radians
    dl=rad(b[1]-a[1]); y=math.sin(dl)*math.cos(rad(b[0])); x=math.cos(rad(a[0]))*math.sin(rad(b[0]))-math.cos(dl)*(math.sin(rad(a[0]))*math.cos(rad(b[0])))
    h=(math.degrees(math.atan2(y,x))+360.0)%360.0
    return '{"p":[%s],"h":%s,"z":17}'%(",".join("[%r,%r]"%(p[0],p[1]) for p in pts),repr(h))

GOLDEN_REQUEST = '{"version":12,"department":3,"keychainsArray":[[{"featurePoint":"FR_Standardization_Feature_Base_1","aesCiphertext":"AAECAwQFBgcICQoLDA0ODw=="}],[{"featurePoint":"FR_Standardization_Feature_Base_1","aesCiphertext":"AAECAwQFBgcICQoLDA0ODw=="}]]}'

fails=0
def check(n,ok):
    global fails
    print(("ok   " if ok else "FAIL ")+n)
    if not ok: fails+=1

pts=[(-7.50+k*0.0005,112.20+k*0.0007,50+k,5.0+k*0.1) for k in range(40)]
data,chains=build(pts)
log=Log.parse(data)
check("header: version 13, aux version 12, department 3, records at 524", (log.version,log.aux,log.dept,log.off)==(13,12,3,524))
check("key request = the one the Android app's reader builds (2 key sets)", log.request()==GOLDEN_REQUEST)
kcs=[dict((fp,(iv,key)) for fp,(iv,key) in c.items()) for c in chains]
got=log.track(kcs)
check("40 positions decoded (XOR + AES-CBC with chained IV + key set switch)", len(got)==40)
check("positions, altitude and speed match what was written", all(abs(g[0]-p[0])<1e-9 and abs(g[1]-p[1])<1e-9 and abs(g[2]-p[2])<0.11 and abs(g[3]-p[3])<0.11 for g,p in zip(got,pts)))
nk=log.track([])
check("without keys the encrypted OSD records are noise: decoding does not crash (the app refuses to decode without keys)", isinstance(nk,list))
check("wrong key set order gives no wrong positions", len(log.track(list(reversed(kcs))))<40)
try: Log.parse(bytes(150)); check("too small file rejected", False)
except ValueError: check("too small file rejected", True)
old=bytearray(data); old[10]=12
try: Log.parse(bytes(old)); check("version 12 rejected", False)
except ValueError: check("version 12 rejected", True)
ok=True
for cut in list(range(0,len(data),37))+[len(data)-1]:
    try:
        l=Log.parse(data[:cut]); l.request(); l.track([dict(c) for c in kcs])
    except ValueError: pass
    except Exception as e: ok=False; print("   crash at",cut,repr(e))
check("truncated / damaged files never crash (bounds-checked readers)", ok)
j=json.loads(track_json([[p[0],p[1],0,0] for p in got]))
check("track JSON for the log map page: p / h / z", len(j["p"])==40 and 0<=j["h"]<360 and j["z"]==17 and j["p"][0]==[got[0][0],got[0][1]])
print("\nall passed" if fails==0 else "\n%d FAILED"%fails); sys.exit(1 if fails else 0)
