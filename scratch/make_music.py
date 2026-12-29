# Made-up songs: silent FLAC files with tags and drawn covers.
import subprocess, math
from PIL import Image, ImageDraw
def cover(name, a, b, kind):
    im = Image.new("RGB", (600, 600)); d = ImageDraw.Draw(im)
    for y in range(600):
        t = y/599; d.line([(0,y),(600,y)], fill=tuple(int(a[i]*(1-t)+b[i]*t) for i in range(3)))
    if kind == 0:
        for r in range(5):
            for c in range(5):
                x, y = 60+c*100, 60+r*100
                d.rectangle([x,y,x+78,y+78], outline=(255,240,215), width=5)
                if (r*3+c*2) % 5 < 2: d.rectangle([x+12,y+12,x+66,y+66], fill=(255,214,140))
    elif kind == 1:
        for k in range(7):
            pts = [(x, 170+k*52+30*math.sin(x/70+k*.7)) for x in range(0, 601, 6)]
            d.line(pts, fill=(200,225,255), width=8)
    else:
        for k in range(8): d.ellipse([60+k*30,140-k*4,300+k*30,380-k*4], outline=(255,220,245), width=6)
    im.save(name, quality=92)
albums = [("Bright Cartography","Atlas of Small Rooms",(196,92,58),(74,32,52),0,["Lamp by the Stairs","Window Facing East","The Third Drawer","A Door Left Ajar"]),
          ("Copper Fable","Ultramarine",(24,70,170),(8,16,62),1,["Harbour in Reverse","Salt on the Compass"]),
          ("Velvet Parallax","Slow Prisms",(150,60,150),(40,20,80),2,["Half-Turn","Glass Meridian"])]
order = []
for artist, album, a, b, kind, songs in albums:
    pic = f"music/{album}.jpg"; cover(pic, a, b, kind)
    for n, s in enumerate(songs, 1):
        f = f"music/{n:02d} {s}.flac"; order.append(f)
        subprocess.run(["ffmpeg","-v","error","-y","-f","lavfi","-i","anullsrc=r=44100:cl=stereo","-i",pic,"-t","214","-map","0:a","-map","1:v","-c:a","flac","-sample_fmt","s16","-c:v","copy","-disposition:v","attached_pic",
            "-metadata",f"title={s}","-metadata",f"artist={artist}","-metadata",f"album={album}","-metadata",f"track={n}",f], check=True)
open("music/order.txt","w").write("\n".join(o.split("/")[1] for o in order)+"\n")
