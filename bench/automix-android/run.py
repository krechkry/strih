# Auto Mix on Android: how CED tiny (through sherpa-onnx) sorts real recordings, with the same windows (1 s, half
# overlap), thresholds and guess rules as engine/AutoMixAnalyzer.kt + model/AutoMix.kt. See README.md.
import os
import sherpa_onnx as so, numpy as np, librosa, glob, sys, os, json
D=os.environ.get("CED", "sherpa-onnx-ced-tiny-audio-tagging-2024-04-19")
tg=so.AudioTagging(so.AudioTaggingConfig(model=so.AudioTaggingModelConfig(ced=D+"/model.int8.onnx",num_threads=2),labels=D+"/class_labels_indices.csv",top_k=527))
SPEECH=set(map(int,os.environ.get("SPEECH","0,1,2,3,4,5").split(",")))
MUSIC=set(map(int,os.environ.get("MUSIC","137,27").split(",")))
TS=float(os.environ.get("TS","0.22")); TM=float(os.environ.get("TM","0.5"))
def load(f, sr=44100, dur=None):
    x,_=librosa.load(f,sr=sr,mono=True,duration=dur); return x
def windows(x,sr):
    out=[]
    n=len(x); w=sr; h=sr//2
    starts=range(0,max(1,n-w+1),h) if n>=w else [0]
    for s in starts:
        st=tg.create_stream(); st.accept_waveform(sr,x[s:s+w].astype(np.float32)); ev=tg.compute(st,top_k=527)
        p={e.index:e.prob for e in ev}
        sp=max(p.get(i,0) for i in SPEECH); mu=max(p.get(i,0) for i in MUSIC)
        out.append((sp>TS, mu>TM and (os.environ.get("MOS","1")!="1" or not sp>TS), sp, mu))
    return out
def guess(speech,music,length,vo=False):
    if vo: return "dialogue"
    if speech>=0.3 and speech>=music: return "dialogue"
    if music>=0.35: return "music"
    if speech>=0.15: return "dialogue"
    return "effects" if length<=8 else "ambience"
def classify(x,sr):
    ws=windows(x,sr); n=max(1,len(ws))
    s=sum(w[0] for w in ws)/n; m=sum(w[1] for w in ws)/n
    return guess(s,m,len(x)/sr), s, m, np.mean([w[2] for w in ws]), np.mean([w[3] for w in ws])
sr=44100
libri=[load(f,sr) for f in ["5703-47212-0000.ogg","3436-172162-0000.ogg","198-209-0000.ogg"]]
music={os.path.basename(f)[:22]:load(f,sr,30) for f in glob.glob("*.ogg") if not f[0].isdigit()}
cases=[]
for i,x in enumerate(libri): cases.append((f"speech libri{i+1}","dialogue",x))
for k,x in music.items(): cases.append((f"music {k}","music",x))
def mix(a,b,db):
    n=min(len(a),len(b)); b=b[:n]*(10**(db/20))*np.sqrt((a[:n]**2).mean()/max((b[:n]**2).mean(),1e-9)); return a[:n]+b
ml=list(music.values())
for i,x in enumerate(libri):
    for db in (-12,-6):
        cases.append((f"speech+music libri{i+1} {db}dB","dialogue",mix(x,ml[i*2%len(ml)],db)))
def esc(c): return [load(f,sr) for f in sorted(glob.glob(f"esc/{c}__*"))]
for c in ["rain","wind","sea_waves","train","engine","crackling_fire","helicopter"]:
    cases.append((f"ambience {c} 20s","ambience",np.concatenate(esc(c))))
street=np.concatenate([esc("engine")[0],esc("car_horn")[0],esc("footsteps")[0],esc("siren")[0]])
cases.append(("ambience street mix 20s","ambience",street))
for c in ["door_wood_knock","glass_breaking","dog","clapping","can_opening","fireworks","car_horn","siren"]:
    cases.append((f"effect {c} 5s","effects",esc(c)[0]))
ok=0
for name,exp,x in cases:
    g,s,m,ps,pm=classify(x,sr); ok+=g==exp
    print(f"{'OK ' if g==exp else 'XX '} {name:40s} expected {exp:9s} got {g:9s} speech {s:.2f} music {m:.2f} (mean p {ps:.2f}/{pm:.2f})")
print(f"{ok}/{len(cases)}")
