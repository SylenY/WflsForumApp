import json, subprocess, pathlib
root=pathlib.Path('TeaHouse/Assets.xcassets')
folder=root/'AppIcon.appiconset'
folder.mkdir(exist_ok=True,parents=True)
images=[]
for size,scale in [(1024,0)]+[(n,k) for n in (16,32,128,256,512) for k in (1,2)]:
    file=f'icon-{size}-{scale}.png'
    opts=['-alpha','off']
    if scale:
        opts += ['(', '-size','1024x1024','xc:black','-fill','white','-draw','roundrectangle 0,0 1023,1023 222,222',')','-compose','CopyOpacity','-composite','-compose','Over','-resize',str(round(size*scale*0.83)),'-background','none','-gravity','center','-extent',f'{size*scale}x{size*scale}']
    subprocess.run(['magick','Scripts/icon.svg',*opts,'-depth','8','-strip',str(folder/file)],check=True)
    e=dict(filename=file,size=f'{size}x{size}',idiom='mac' if scale else 'universal')
    if scale:e['scale']=str(scale)+'x'
    else:e['platform']='ios'
    images.append(e)
info=dict(author='xcode',version=1)
(root/'Contents.json').write_text(json.dumps(dict(info=info)))
(folder/'Contents.json').write_text(json.dumps(dict(info=info,images=images),indent=2))
