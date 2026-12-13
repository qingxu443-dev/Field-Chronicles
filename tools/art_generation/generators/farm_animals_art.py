from PIL import Image, ImageDraw
import os
OUT='art'
def p(size, bg=(0,0,0,0)):
    return Image.new('RGBA', size, bg)
def save(im,name):
    im.save(os.path.join(OUT,name))

# ---------- 鸡舍 2x2 (64x64) ----------
im=p((64,64)); d=ImageDraw.Draw(im)
# shadow
d.ellipse([6,54,60,63], fill=(0,0,0,38))
# body
d.rectangle([8,28,56,56], fill=(214,178,132,255), outline=(120,88,58,255))
# plank lines
for y in range(34,56,8): d.line([9,y,55,y], fill=(188,150,106,255))
# roof
d.polygon([(4,30),(32,10),(60,30)], fill=(172,64,52,255), outline=(104,38,32,255))
d.polygon([(8,28),(32,13),(56,28)], fill=(198,82,64,255))
# door
d.rectangle([25,40,39,56], fill=(96,60,38,255), outline=(64,38,24,255))
d.arc([26,37,38,50],180,360,fill=(64,38,24,255))
# nesting window
d.rectangle([12,36,22,44], fill=(255,232,170,255), outline=(120,88,58,255))
for i in range(3): d.line([13,40+i*2,21,40+i*2], fill=(232,190,100,255))
# sign egg
d.ellipse([43,36,49,42], fill=(250,246,228,255), outline=(190,180,150,255))
# posts
d.rectangle([7,52,10,58], fill=(120,88,58,255)); d.rectangle([54,52,57,58], fill=(120,88,58,255))
save(im,'building_chicken_coop.png')

# ---------- 牛棚 3x2 (96x64) ----------
im=p((96,64)); d=ImageDraw.Draw(im)
d.ellipse([6,54,90,63], fill=(0,0,0,40))
d.rectangle([8,26,82,56], fill=(208,170,124,255), outline=(112,80,52,255))
for y in range(34,56,8): d.line([9,y,81,y], fill=(184,144,100,255))
d.polygon([(4,28),(45,8),(86,28)], fill=(168,60,48,255), outline=(100,36,28,255))
d.polygon([(8,26),(45,11),(82,26)], fill=(196,78,62,255))
# big double doors
d.rectangle([30,36,62,56], fill=(108,68,42,255), outline=(62,38,22,255))
d.line([46,36,46,56], fill=(62,38,22,255), width=2)
for x in range(33,60,7): d.line([x,38,x,54], fill=(132,86,54,255))
# cross beams
d.line([31,46,61,46], fill=(62,38,22,255), width=2)
# hay
d.rectangle([14,46,26,54], fill=(224,186,86,255), outline=(150,112,40,255))
for i in range(3): d.line([15,48+i*2,25,48+i*2], fill=(244,212,120,255))
# silo
d.rectangle([83,18,94,56], fill=(196,198,188,255), outline=(110,112,104,255))
d.ellipse([83,12,94,24], fill=(176,180,172,255), outline=(110,112,104,255))
for y in range(26,56,8): d.line([84,y,93,y], fill=(168,172,164,255))
save(im,'building_cow_barn.png')

# ---------- 腌渍桶 2x2 (64x64) ----------
im=p((64,64)); d=ImageDraw.Draw(im)
d.ellipse([7,54,57,63], fill=(0,0,0,38))
# two crocks
d.rounded_rectangle([13,24,33,56],6, fill=(170,112,78,255), outline=(96,58,38,255))
d.rounded_rectangle([34,28,53,56],6, fill=(186,126,86,255), outline=(96,58,38,255))
# lids
d.rectangle([11,20,35,26], fill=(222,190,140,255), outline=(96,58,38,255))
d.rectangle([32,24,55,30], fill=(222,190,140,255), outline=(96,58,38,255))
# brine shine
d.arc([16,30,30,42],0,180,fill=(240,190,120,255))
# labels
d.rectangle([17,42,29,52], fill=(246,238,210,255), outline=(150,120,80,255))
d.line([19,46,27,46], fill=(120,90,60,255)); d.line([19,49,25,49], fill=(120,90,60,255))
# little red chili on right
d.line([40,42,46,36], fill=(206,58,48,255), width=2)
d.ellipse([44,32,48,37], fill=(206,58,48,255))
save(im,'building_pickling_crocks.png')

# ---------- 动物：母鸡 32x24 ----------
im=p((32,24)); d=ImageDraw.Draw(im)
d.ellipse([3,20,29,23], fill=(0,0,0,30))
# body
d.ellipse([6,7,24,21], fill=(248,238,214,255), outline=(150,120,80,255))
# wing
d.ellipse([10,11,18,19], fill=(226,206,170,255), outline=(150,120,80,255))
# head
d.ellipse([18,3,27,13], fill=(248,238,214,255), outline=(150,120,80,255))
# comb
d.rectangle([20,1,22,4], fill=(206,58,48,255)); d.rectangle([23,1,25,4], fill=(206,58,48,255))
# beak
d.polygon([(27,7),(31,9),(27,10)], fill=(238,166,48,255))
# eye
d.rectangle([23,6,24,7], fill=(40,36,32,255))
# legs
d.line([11,21,10,23], fill=(234,164,48,255)); d.line([16,21,17,23], fill=(234,164,48,255))
# tail
d.polygon([(6,8),(2,6),(4,12)], fill=(230,210,176,255), outline=(150,120,80,255))
save(im,'animal_chicken.png')

# ---------- 动物：奶牛 48x32 ----------
im=p((48,32)); d=ImageDraw.Draw(im)
d.ellipse([4,27,44,31], fill=(0,0,0,30))
# body
d.ellipse([5,8,36,27], fill=(246,242,232,255), outline=(120,110,100,255))
# patches
d.ellipse([10,11,18,18], fill=(58,54,52,255)); d.ellipse([22,15,30,24], fill=(58,54,52,255)); d.ellipse([13,20,19,26], fill=(58,54,52,255))
# head
d.ellipse([32,7,45,24], fill=(246,242,232,255), outline=(120,110,100,255))
# ears
d.ellipse([30,9,35,14], fill=(244,224,218,255), outline=(120,110,100,255))
d.ellipse([42,9,47,14], fill=(244,224,218,255), outline=(120,110,100,255))
# horns
d.line([36,7,37,3], fill=(232,220,180,255), width=2); d.line([42,7,41,3], fill=(232,220,180,255), width=2)
# snout
d.ellipse([37,17,45,23], fill=(236,186,178,255), outline=(150,100,90,255))
d.rectangle([39,19,40,20], fill=(120,70,66,255)); d.rectangle([42,19,43,20], fill=(120,70,66,255))
# eyes
d.rectangle([36,11,37,12], fill=(40,36,32,255)); d.rectangle([42,11,43,12], fill=(40,36,32,255))
# legs
for x in (10,17,27,34): d.rectangle([x,25,x+4,30], fill=(236,232,222,255), outline=(120,110,100,255))
# tail
d.line([6,12,2,17], fill=(120,110,100,255), width=2)
save(im,'animal_cow.png')
