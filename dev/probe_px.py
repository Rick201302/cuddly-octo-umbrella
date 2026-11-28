from PIL import Image
p = 'D:/deepseek/AI_NAS/TacticalStrike/dev/'
a = Image.open(p + 'dune_high_nossao.png').convert('RGB')
b = Image.open(p + 'dune_high_lean07.png').convert('RGB')
for name, im in (('ssao_on', b), ('ssao_off', a)):
    print(name, 'wedge', im.getpixel((370, 640)), 'lit', im.getpixel((700, 700)))
a.crop((1000, 680, 1200, 810)).resize((1200, 780), Image.NEAREST).save(p + 'z_end_nossao.png')
print('ok')
