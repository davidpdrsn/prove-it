# Renders the app icon, a pressure gauge on an enamel tile, to Resources/AppIcon.png.
#
#     just icon
#
# Renders on the CPU. Cycles' Metal backend crashes while compiling kernels.

import bpy, math
from mathutils import Vector
from math import pi, sin, cos, radians
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / 'Resources' / 'AppIcon.png'
bpy.ops.object.select_all(action='SELECT')
bpy.ops.object.delete(use_global=False)
s = bpy.context.scene
s.render.engine = 'CYCLES'
s.cycles.device = 'CPU'
s.cycles.samples = 96
s.cycles.use_denoising = True
s.cycles.max_bounces = 10
s.render.resolution_x = s.render.resolution_y = 1024
s.render.resolution_percentage = 100
s.render.film_transparent = True
s.render.image_settings.color_mode = 'RGBA'
s.view_settings.view_transform = 'AgX'
s.view_settings.look = 'AgX - Medium High Contrast'

def finish(name, rgb, metal, rough, coat=0):
    m = bpy.data.materials.new(name)
    p = m.node_tree.nodes.get('Principled BSDF')
    for key,val in [('Base Color', (*rgb,1)),('Metallic', metal),('Roughness',rough),('Coat Weight',coat),('Coat Roughness',.15)]: p.inputs[key].default_value = val
    return m

case = finish('Petrol fired enamel',(.007,.076,.104),.36,.31,.22)
steel = finish('Polished stainless steel',(.76,.81,.86),1,.145)
satin = finish('Turned stainless steel',(.53,.60,.66),.96,.26)
black = finish('Graphite gasket',(.012,.020,.026),.36,.33)
face = finish('Warm porcelain',(.96,.895,.73),.00,.39,.08)
ink = finish('Carbon scale',(.009,.017,.022),.02,.4)
red = finish('Vermilion lacquer',(.85,.030,.004),.21,.25,.19)
red2 = finish('Vermilion bevel',(.47,.013,.003),.27,.25,.16)
alloy = finish('Nickel brass',(.55,.34,.14),.88,.23)
glass = finish('Sapphire crystal',(.99,.999,1),0,.046)
p = glass.node_tree.nodes.get('Principled BSDF'); p.inputs['IOR'].default_value=1.50; p.inputs['Transmission Weight'].default_value=1
# Let direct light reach the dial without sampling refractive shadow caustics.
nt=glass.node_tree
mix=nt.nodes.new('ShaderNodeMixShader'); path=nt.nodes.new('ShaderNodeLightPath'); transparent=nt.nodes.new('ShaderNodeBsdfTransparent')
nt.links.new(path.outputs['Is Shadow Ray'],mix.inputs[0]); nt.links.new(p.outputs[0],mix.inputs[1]);nt.links.new(transparent.outputs[0],mix.inputs[2]);nt.links.new(mix.outputs[0],nt.nodes['Material Output'].inputs['Surface'])
root = bpy.data.objects.new('Gauge assembly',None); s.collection.objects.link(root)
root.location=(0,.13,.79); root.rotation_euler=(radians(-10),radians(-6),0)

def mesh(name,verts,faces,mat,parent=root,smooth=False):
    me=bpy.data.meshes.new(name); me.from_pydata(verts,[],faces); me.update(); ob=bpy.data.objects.new(name,me); s.collection.objects.link(ob); ob.parent=parent; ob.data.materials.append(mat)
    if smooth:
        for poly in me.polygons: poly.use_smooth=True
    return ob

def bevel(ob,width,seg=4):
    m=ob.modifiers.new('Machined radius','BEVEL'); m.width=width; m.segments=seg
    n=ob.modifiers.new('Plane normals','WEIGHTED_NORMAL'); n.keep_sharp=True

def sections(name,loops,mat,parent=root,smooth=False,close=False):
    n=len(loops[0]); k=len(loops); faces=[]
    for j in range(k if close else k-1):
        for i in range(n): faces.append((j*n+i,j*n+(i+1)%n,((j+1)%k)*n+(i+1)%n,((j+1)%k)*n+i))
    if not close: faces += [tuple(reversed(range(n))),tuple(range((k-1)*n,k*n))]
    return mesh(name,sum(loops,[]),faces,mat,parent,smooth)

def turn(name,rz,mat,n=192,parent=root,close=False):
    return sections(name,[[(r*cos(2*pi*i/n),r*sin(2*pi*i/n),z) for i in range(n)] for r,z in rz],mat,parent,True,close)

def tile_ring(a,z):
    pts=[]
    for i in range(256):
        t=2*pi*i/256; x=cos(t); y=sin(t); r=a/(abs(x)**5.1+abs(y)**5.1)**(1/5.1); pts.append((r*x,r*y,z))
    return pts
sections('Enamel plinth',[tile_ring(a,z) for a,z in [(1.90,-.18),(1.98,-.15),(2,-.08),(2,.01),(1.994,.055),(1.975,.09),(1.94,.113),(1.89,.122),(1.76,.124)]],case,None,True)
turn('Back shell',[(1.49,-.33),(1.56,-.30),(1.60,-.23),(1.62,.075),(1.596,.13),(1.48,.13),(1.476,-.015),(1.44,-.052)],satin)
turn('Case seam',[(1.611,-.065),(1.622,-.052),(1.622,-.025),(1.61,-.016)],black)
turn('Rolled bright bezel',[(1.495,.04),(1.60,.045),(1.637,.08),(1.655,.131),(1.652,.185),(1.635,.221),(1.605,.25),(1.55,.276),(1.50,.28),(1.467,.271),(1.445,.242),(1.435,.191),(1.442,.12)],steel,close=True)
turn('Crystal seal',[(1.425,.117),(1.465,.12),(1.463,.233),(1.45,.244),(1.429,.233)],black,close=True)
turn('Dial',[(1.439,.036),(1.442,.049),(1.442,.064),(1.431,.069)],face)

def prism(name,pts,z,depth,mat,b=.003):
    obj=sections(name,[[(x,y,h) for x,y in pts] for h in (z,z+depth)],mat); bevel(obj,b,3); return obj

def index(t,length,width,mat,r=1.361):
    u=(sin(t),cos(t)); v=(cos(t),-sin(t))
    prism('Scale division',[(u[0]*d+v[0]*w,u[1]*d+v[1]*w) for d,w in [(r-length,-width/2),(r-length,width/2),(r,width/2),(r,-width/2)]],.069,.008,mat)
for i in range(25):
    big=i%3==0; selected = i==15
    index(radians(-132+11*i),.255 if big else .095,.094 if selected else (.065 if big else .025),red if selected else ink)
# The printed hairline joins the roots of the outer scale.
arc=[]
for i in range(161):
    t=radians(-132+264*i/160); arc.extend([(r*sin(t),r*cos(t),.07) for r in (1.346,1.36)])
mesh('Scale arc',arc,[(2*i,2*i+1,2*i+3,2*i+2) for i in range(160)],ink)
# A pair of flush screw heads secures the porcelain dial.
for x in (-.32,.32):
    head=turn('Recessed screw',[(.050,.069),(.049,.075),(.043,.085),(.036,.087)],satin,n=64);head.location=(x,-.94,0)
    slot=prism('Dark screw slot',[(-.031,-.005),(.031,-.005),(.031,.005),(-.031,.005)],.087,.001,black,.001);slot.rotation_euler.z=radians(32);slot.location=(x,-.94,0)
angle=radians(33)

def along(w,d): return (cos(angle)*w+sin(angle)*d,-sin(angle)*w+cos(angle)*d)
pts=[(-.083,-.34),(.083,-.34),(.111,.025),(.011,1.16),(-.011,1.16),(-.111,.025)]
# The two top facets meet on the pointer's spine.
verts=[(*along(w,d),.134) for w,d in pts]+[(*along(0,d),.177) for d in (-.34,.025,1.16)]
needle=mesh('Folded lance',verts,[(0,1,6),(1,2,7,6),(2,3,8,7),(3,4,8),(4,5,7,8),(5,0,6,7)],red)
needle.data.materials.append(red2)
for i in (1,2): needle.data.polygons[i].material_index=1
m=needle.modifiers.new('Enamel thickness','SOLIDIFY');m.thickness=.016
bevel(needle,.007)
turn('Pointer bearing',[(.165,.090),(.172,.123),(.17,.173),(.144,.199),(.118,.201)],black)
turn('Spindle cap',[(.12,.182),(.126,.195),(.116,.212),(.102,.220),(.068,.225)],satin)
# Both crystal surfaces follow the same shallow dome.
def dome(r): return .233+.121*(1-(r/1.449)**2)
radii=[1.449*i/32 for i in range(1,33)]
crystal=turn('Domed sapphire',[(r,dome(r)-.040) for r in radii]+[(r,dome(r)) for r in reversed(radii)],glass)
# A short threaded inlet distinguishes a pressure gauge from a clock.
port=bpy.data.objects.new('Inlet axis',None);s.collection.objects.link(port);port.parent=root
v=Vector((-.48,-.877,0)).normalized();port.location=(1.54*v.x,1.54*v.y,-.132);port.rotation_euler=v.to_track_quat('Z','Y').to_euler()
turn('Inlet neck',[(.134,0),(.134,.22)],alloy,parent=port)
hexnut=turn('Spanner flats',[(.225,.17),(.225,.37)],alloy,n=6,parent=port);bevel(hexnut,.027,3)
for poly in hexnut.data.polygons: poly.use_smooth=False
turn('Thread root',[(.137,.34),(.137,.545),(.12,.566)],alloy,parent=port)
for i in range(4):
    z=.37+.045*i;turn('Inlet thread',[(.136,z),(.155,z+.009),(.155,z+.018),(.136,z+.035)],alloy,n=72,parent=port)

s.world.node_tree.nodes['Background'].inputs[0].default_value=(.64,.70,.80,1)
s.world.node_tree.nodes['Background'].inputs[1].default_value=.44

# Broad dark flags break up the sky reflection in the curved bezel.
w=s.world.node_tree
normal=w.nodes.new('ShaderNodeTexCoord'); proj=w.nodes.new('ShaderNodeVectorMath');proj.operation='DOT_PRODUCT';proj.inputs[1].default_value=(.86,.5,.09)
w.links.new(normal.outputs['Normal'],proj.inputs[0]); sky=w.nodes.new('ShaderNodeValToRGB'); ramp=sky.color_ramp;ramp.interpolation='EASE'
for pos,col in [(0,(.55,.65,.82)),(.26,(.78,.82,.85)),(.43,(.055,.074,.10)),(.61,(.048,.066,.086)),(.80,(.65,.71,.75)),(1,(1,1,1))]:
    e=ramp.elements[0] if pos==0 else ramp.elements[-1] if pos==1 else ramp.elements.new(pos);e.color=(*col,1)
w.links.new(proj.outputs['Value'],sky.inputs[0]);w.links.new(sky.outputs[0],w.nodes['Background'].inputs[0])

def light(name,loc,power,sx,sy,color):
    data=bpy.data.lights.new(name,'AREA');data.energy=power;data.shape='RECTANGLE';data.size=sx;data.size_y=sy;data.color=color
    ob=bpy.data.objects.new(name,data);s.collection.objects.link(ob);ob.location=loc;ob.rotation_euler=(Vector((0,0,.2))-ob.location).to_track_quat('-Z','Y').to_euler()
light('Large overhead silk',(-4.7,5,4.8),680,2.7,5,(1,.94,.86))
light('Strip at right',(4,1,3.7),280,.85,5,(.80,.90,1))
light('Low softbox',(-2,-4,3),125,3,1.4,(1,.89,.79))
cam=bpy.data.cameras.new('Orthographic');ob=bpy.data.objects.new('Camera',cam);s.collection.objects.link(ob);ob.location=(0,0,12);ob.rotation_euler=(0,0,0);cam.type='ORTHO';cam.ortho_scale=4.97;s.camera=ob
s.render.filepath=str(OUT)
bpy.ops.render.render(write_still=True)
