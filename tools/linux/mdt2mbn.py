# SPDX-License-Identifier: GPL-2.0-only
"""Merge a Qualcomm split firmware (X.mdt + X.b00..bNN) into one ELF .mbn (what mainline expects).
usage: python3 -I mdt2mbn.py <dir-with-files> <name e.g. adsp> <out.mbn>
Each program header i whose data is not inside the .mdt is read from <name>.bNN (NN = i) and
written at its p_offset."""
import struct,sys,os
d,name,out=sys.argv[1:4]
mdt=open(os.path.join(d,name+'.mdt'),'rb').read()
assert mdt[:4]==b'\x7fELF'
is64=mdt[4]==2
if is64: phoff,=struct.unpack_from('<Q',mdt,0x20); phentsize,phnum=struct.unpack_from('<HH',mdt,0x36)
else:    phoff,=struct.unpack_from('<I',mdt,0x1c); phentsize,phnum=struct.unpack_from('<HH',mdt,0x2a)
segs=[]
for i in range(phnum):
    o=phoff+i*phentsize
    if is64: _,_,off,_,_,filesz,_,_=struct.unpack_from('<IIQQQQQQ',mdt,o)
    else:    _,off,_,_,filesz,_,_,_=struct.unpack_from('<IIIIIIII',mdt,o)
    segs.append((i,off,filesz))
size=max([len(mdt)]+[off+sz for _,off,sz in segs])
buf=bytearray(size); buf[:len(mdt)]=mdt
used=0
for i,off,sz in segs:
    if sz==0: continue
    if off+sz<=len(mdt): continue
    f=os.path.join(d,'%s.b%02d'%(name,i))
    data=open(f,'rb').read(); assert len(data)>=sz,(f,len(data),sz)
    buf[off:off+sz]=data[:sz]; used+=1
open(out,'wb').write(buf); print(out,len(buf),'bytes,',phnum,'segments,',used,'from .bNN files')
