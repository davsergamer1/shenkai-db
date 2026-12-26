import cv2 as c,numpy as np,subprocess as sp,imageio_ffmpeg as ff
p='trailer/ShenKai_DB_Trailer.mp4'
v=c.VideoCapture(p)
print(v.get(7),v.get(5))
frames=[]
for a in [1,2,4,7,10,14,16,19,23,26,30,31.6,32.4,34,38,44,47,49,51,55,56.6,58,63,69,71,74,76,78,79.3,82,86,89.97]:
 v.set(1,int(a*60));ok,f=v.read();assert ok
 frames.append(c.resize(f,(300,169)))
c.imwrite('trailer/revision_final.jpg',np.vstack([np.hstack(frames[i:i+4]) for i in range(0,len(frames),4)]))
s=sp.run([ff.get_ffmpeg_exe(),'-hide_banner','-i',p,'-vn','-af','volumedetect','-f','null','-'],capture_output=True,text=True)
print(*[l for l in s.stderr.splitlines() if 'volume:' in l or 'Stream #0:0[0x1]' in l or 'Duration:' in l or 'Chapter #' in l],sep='\n')
