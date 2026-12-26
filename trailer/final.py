from pathlib import Path
import os,subprocess as sp,imageio_ffmpeg as ff,numpy as np,cv2 as cv,wave
os.chdir(Path(__file__).parent)
exe=ff.get_ffmpeg_exe()
def file(n):return 'fuentes/'+n+'.mp4'
def sound():
 with wave.open('orquesta.wav') as w:
  assert w.getnchannels()==2 and w.getframerate()==48000
  m=np.frombuffer(w.readframes(4320000),'<i2').reshape(-1,2).astype(float)
 assert len(m)==4320000
 print('rms per 5s',np.round(np.sqrt((m.reshape(18,-1)**2).mean(1)),1))
 m*=.89*32767/max(1,np.max(abs(m)))
 m[-72000:]*=np.linspace(1,0,72000)[:,None]
 with wave.open('musica.wav','wb') as w:
  w.setparams((2,2,48000,0,'NONE',''));w.writeframes(m.astype('<i2').tobytes())

cuts=[
 (0,'ssj',4.09),(1.5,'ozaru',5.19),(3,'dragon',16.24),
 (5,'plaza',18.42,1.08),(9.5,'city',5.38,1.54),(12,'dojo',6.14,1.37),
 (15,'selection',1.4,1.53),(20,'flight',5.34,1.17),
 (25,'combo',.97),(29,'diagonal',6.53,1.04),(32,'diagonal',9.65,1.13),
 (35,'plaza',23.85,1.2),(37,'dragon',4.06,1.01),
 (40,'dragon',7.22,1.63),(43,'dragon',16.02,1.55),
 (46,'choque',5.15,.89),(48,'duelo',8.28,.95),(50,'duelo',10.18,1.06),
 (57,'ssj',2.12,1.52),(60,'ssj',7.36,1.22),(63,'ssj',11.03,1.33),
 (67,'ssj',17.12,1.45),
 (70,'impacto',5.46,1.36),(75,'impacto',12.26,1.12),
 (81,'final',5.3,1.4)]

ass=r"""[Script Info]
ScriptType: v4.00+
PlayResX: 1920
PlayResY: 1080
[V4+ Styles]
Format: Name,Fontname,Fontsize,PrimaryColour,SecondaryColour,OutlineColour,BackColour,Bold,Italic,Underline,StrikeOut,ScaleX,ScaleY,Spacing,Angle,BorderStyle,Outline,Shadow,Alignment,MarginL,MarginR,MarginV,Encoding
Style: Line,Impact,76,&H00FFFFFF,&H00FFFFFF,&H00120D09,&H90000000,0,-1,0,0,100,100,2,0,1,2,1,2,64,64,13,1
Style: Fine,Segoe UI,35,&H00FFFFFF,&H00FFFFFF,&H00120D09,&H90000000,-1,0,0,0,100,100,6,0,1,2,2,5,0,0,0,1
Style: Title,Impact,211,&H0042D9FF,&H00FFFFFF,&H00120D09,&H80000000,0,-1,0,0,100,100,1,0,1,8,9,5,0,0,0,1
[Events]
Format: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text
"""
def time(t):return f"0:{int(t//60):02}:{t%60:05.2f}"
def cue(a,b,msg,style="Line"):
 global ass
 ass+=f"Dialogue: 0,{time(a)},{time(b)},{style},,0,0,0,,"+r"{\fad(150,200)}"+msg+"\n"
def line(a,b,s):
 cue(a,b,s.replace('|',r'{\c&H42DAFF&}'))

line(.08,4.95,'¿HASTA DÓNDE LLEGA |TU PODER?')
line(5,9.5,'EXPLORA |UN MUNDO ABIERTO')
line(9.5,14.95,'DE LA CIUDAD |AL DOJO')
line(15,20,'ELIGE |TU RAZA')
line(20,25,'SURCA |LOS CIELOS')
line(25,29,'ENCADENA |TUS GOLPES')
line(29,32,'CONCENTRA |TU KI')
line(32,35,'|¡KAMEHAMEHA!')
line(35,40,'REÚNE |LAS SIETE ESFERAS')
line(40,46,'INVOCA |AL DRAGÓN')
line(46,50,'ENFRÉNTATE |AL OZARU')
line(50,53.5,'RESISTE |SU ATAQUE')
line(53.5,57,'GANA EL |CHOQUE DE PODER')
line(57,61,'ROMPE |TUS LÍMITES')
line(61,66.9,'TRANSFÓRMATE EN |SUPER SAIYAJIN')
line(67,70,'LLEVA TU PODER |MÁS ALLÁ')
line(70,75,'REÚNE LA ENERGÍA |DE TODOS')
line(75,81,'|¡GENKI DAMA!')
cue(81.2,86.8,r'{\pos(960,132)\fs42}EN DESARROLLO   /   ROBLOX','Fine')
cue(81.2,86.8,r'{\pos(960,946)\c&H42DAFF&\fs46}SIGUE A R&C STUDIOS EN ROBLOX','Fine')

Path('mensajes.ass').write_text(ass,encoding='utf8')
with open('escenas.txt','w',encoding='utf8') as h:
 print(';FFMETADATA1',file=h)
 for a,b,n in zip([0,5,15,35,46,57,70,81],[5,15,35,46,57,70,81,90],['Despertar','Mundo','Combate','Invoca al dragón','Ozaru','Transformación','Genki Dama','ShenKai DB']):
  print(f'[CHAPTER]\nTIMEBASE=1/1000\nSTART={a*1000}\nEND={b*1000}\ntitle={n}',file=h)
sound()
inputs=[]
graph=[]
labels=[]
with open('guion.tsv','w',encoding='utf8') as f:
 print('Entrada\tSalida\tArchivo\tSegundo de origen\tOrigen',file=f)
 for i,(at,n,start,*extra) in enumerate(cuts):
  end=cuts[i+1][0] if i+1<len(cuts) else 90
  speed=extra[0] if extra else 1
  origin='Cámara libre en Studio' if n in ('plaza','dojo','city','snow','final','hero','diagonal','genki','impacto','choque','ozaru','duelo') else 'Juego en Studio'
  print(at,end,Path(file(n)).name,start,origin,sep='\t',file=f)
  inputs+=['-threads','1','-ss',str(start),'-t',str((end-at)*speed+.2),'-i',file(n)]
  crop='crop=1616:784'

  graph.append(f'[{i}:v]{crop},setpts=(PTS-STARTPTS)/{speed},fps=60,tpad=stop_mode=clone:stop_duration=0.3,trim=end_frame={round((end-at)*60)},setsar=1[v{i}]')
  labels.append(f'[v{i}]')

graph.append(f"[{len(cuts)+2}:v]scale=1280:640:flags=lanczos,format=rgba,fade=t=in:st=81:d=0.7:alpha=1[logo]")
graph.append(''.join(labels)+f"concat=n={len(cuts)}:v=1:a=0,scale=1920:932:flags=lanczos,pad=1920:1080:0:74,setsar=1,eq=contrast=1.025:saturation=1.05,drawbox=x=0:y=74:w=1920:h=932:color=black@0.52:t=fill:enable='gte(t,81)',fade=t=out:st=86:d=2[under];[under][logo]overlay=x=(W-w)/2:y=(H-h)/2:enable='gte(t,81)':shortest=1,ass=mensajes.ass[out]")
sp.run([exe,'-y','-loglevel','error','-filter_complex_threads','4',*inputs,'-i','musica.wav','-i','escenas.txt','-loop','1','-framerate','12','-i','../bot de discord/arte/shenkai_logo.png','-filter_complex',';'.join(graph),'-map','[out]','-map',str(len(cuts))+':a','-map_chapters',str(len(cuts)+1),'-c:v','libx264','-crf','17','-preset','veryfast','-pix_fmt','yuv420p','-c:a','aac','-b:a','256k','-movflags','+faststart','ShenKai_DB_Trailer.mp4'],check=True)
