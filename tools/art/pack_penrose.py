#!/usr/bin/env python3
"""Validate and pack the pinned Plate 001 frameClip geometry (offline, stdlib only)."""
import hashlib,re,sys
p=sys.argv[1] if len(sys.argv)>1 else "what-world-001.svg"; raw=open(p,"rb").read()
expected="e4d452c4f31059114cfab1ef331b57b9a0e3ee891fd78d10afe2a4473e639f25"
assert len(raw)==97065 and hashlib.sha256(raw).hexdigest()==expected
s=raw.decode(); g=s[s.index('<g clip-path="url(#frameClip)">'):s.index('</g>',s.index('<g clip-path="url(#frameClip)">'))]
paths=re.findall(r'<path\s+d="([^"]+)"\s+fill="(#[0-9A-Fa-f]{6})"(?:\s+fill-opacity="([^"]+)")?\s*/>',g); assert len(paths)==13
records=[]
for ci,(d,c,o) in enumerate(paths):
    for x,y,tail in re.findall(r'M(-?\d+),(-?\d+)(.*?)(?:Z|$)',d):
        pts=[(int(x),int(y))]+[(int(a),int(b)) for a,b in re.findall(r'L(-?\d+),(-?\d+)',tail)]
        assert len(pts) in (3,4); records.append((ci,pts))
p=bytearray(b'PF\x01'+bytes([len(paths)]))
for d,c,o in paths: p+=bytes.fromhex(c[1:])+bytes([round(float(o)*100)])
p+=len(records).to_bytes(2,"big")
for ci,pts in records:
    p.append(ci|(0x80 if len(pts)==3 else 0)); x,y=pts[0]; p+=x.to_bytes(2,"big",signed=True)+y.to_bytes(2,"big",signed=True)
    for a,b in pts[1:]: p+=(a-x).to_bytes(1,"big",signed=True)+(b-y).to_bytes(1,"big",signed=True); x,y=a,b
assert len(p)==9865
print(f"frameClip fills={len(paths)} rhombs={len(records)} triangles={sum(len(q)==3 for _,q in records)} payload={len(p)} payload-sha256={hashlib.sha256(p).hexdigest()} source-sha256={hashlib.sha256(raw).hexdigest()}")
