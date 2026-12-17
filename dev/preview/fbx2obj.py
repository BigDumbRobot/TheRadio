import bpy, sys
a = sys.argv[sys.argv.index("--") + 1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.fbx(filepath=a[0])
img = bpy.data.images.load(a[1])
for o in bpy.context.scene.objects:
    if o.type == 'MESH':
        m = bpy.data.materials.new("radio"); m.use_nodes = True
        t = m.node_tree.nodes.new("ShaderNodeTexImage"); t.image = img
        m.node_tree.links.new(t.outputs["Color"], m.node_tree.nodes["Principled BSDF"].inputs["Base Color"])
        o.data.materials.clear(); o.data.materials.append(m)
        print("mesh", o.name, [round(x, 3) for x in o.dimensions])
bpy.ops.wm.obj_export(filepath=a[2], export_materials=True, path_mode="RELATIVE", forward_axis="NEGATIVE_Z", up_axis="Y")
