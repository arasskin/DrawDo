#!/usr/bin/env python3
"""Bake original animations to bounded RGBA sprite sheets; Pillow is build-only.
Run with: build/tools-env/bin/python tools/art.py
Runtime format is little-endian: magic, count; per asset: name[32], width,
height, frames, columns, durations[frames] in ms, then premultiplied RGBA atlas.
"""
from pathlib import Path
import struct
from PIL import Image
app=Path(__file__).resolve().parents[1]
names=['penguin.webp','fish.webp','star.gif','dancing.gif','heart.gif','movies.gif','settings-slow.gif']
out=bytearray(b'FART'+struct.pack('<I',len(names)))
for name in names:
 im=Image.open(app.parent/'assets/animated'/name)
 frames=[];durations=[]
 # Preserve source detail and timing; do not magnify tiny originals in the atlas.
 side=min(256,max(im.size)); tile_side=side+2 # one transparent texel around every frame
 for i in range(im.n_frames):
  im.seek(i);frame=im.convert('RGBA');frame.thumbnail((side,side),Image.Resampling.LANCZOS)
  tile=Image.new('RGBA',(tile_side,tile_side));tile.paste(frame,((tile_side-frame.width)//2,(tile_side-frame.height)//2))
  frames.append(tile);durations.append(max(20,im.info.get('duration',100)))
 columns=min(16,4096//tile_side,len(frames));rows=(len(frames)+columns-1)//columns
 atlas=Image.new('RGBA',(columns*tile_side,rows*tile_side))
 for i,f in enumerate(frames):atlas.paste(f,((i%columns)*tile_side,(i//columns)*tile_side))
 data=bytearray(atlas.tobytes())
 for i in range(0,len(data),4):
  a=data[i+3]
  for j in range(3):data[i+j]=(data[i+j]*a+127)//255
 out+=name.encode().ljust(32,b'\0')+struct.pack('<4I',tile_side,tile_side,len(frames),columns)
 out+=struct.pack('<%dI'%len(frames),*durations)+data
 print(name,len(frames),'frames',len(data)//1024,'KiB')
(app/'assets/art.bin').write_bytes(out)
print('Total:',len(out)//1024,'KiB')
