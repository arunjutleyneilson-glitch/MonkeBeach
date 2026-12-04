#!/usr/bin/env python3
"""Convert the Gorilla Tag monke .blend rigs (Blender 3.0, uncompressed) to skinned .glb files.

No Blender needed. Usage:  python3 tools/blend_to_glb.py "<Gtag X.blend>" <out.glb>
Coordinate mapping (Blender Z-up, faces -Y)  ->  glTF/Godot (Y-up, faces -Z):  (x, y, z) -> (-x, z, y)
"""
import sys, json, struct, os
import numpy as np
from blendparse import Blend

BONE_NAMES = {
    'Main': 'Main', 'Head': 'Head',
    'Upper Arm R': 'UpperArm_R', 'Lower Arm R': 'LowerArm_R', 'Wrist R': 'Wrist_R',
    'PinkyF R': 'Pinky_R', 'PointerF R': 'Pointer_R', 'Thumb R': 'Thumb_R',
    'Upper Arm L': 'UpperArm_L', 'Lower Arm L': 'LowerArm_L', 'Wrist L': 'Wrist_L',
    'PinkyF L': 'Pinky_L', 'Pointer L': 'Pointer_L', 'Thumb L': 'Thumb_L',
}

def conv(p):  # Blender -> glTF
    x, y, z = p
    return (-x, z, y)

def idname(b, st): return b.read('ID', st[2])['name'][2:]

def read_bones(b):
    sz = b.layout['Bone'][1]; bones = {}
    for blk in b.blocks:
        if b.structs[blk[3]][0] == 'Bone':
            for i in range(blk[4]):
                s = b.read('Bone', blk[5] + i * sz)
                bones[blk[2] + i * sz] = s
    return bones

def read_mesh(b):
    import struct as st
    E = b.end
    m = b.read('Mesh', b.blocks_of('ME')[0][5])
    def raw(ptr):
        blk = b.block_for(ptr); return blk[5]
    nv, npoly, nl = m['totvert'], m['totpoly'], m['totloop']
    o = raw(m['mvert']); vsz = b.layout['MVert'][1]
    verts = [st.unpack_from(E + '3f', b.data, o + i * vsz) for i in range(nv)]
    o = raw(m['mloop']); lsz = b.layout['MLoop'][1]
    loops = [st.unpack_from(E + 'II', b.data, o + i * lsz)[0] for i in range(nl)]
    o = raw(m['mpoly']); psz = b.layout['MPoly'][1]
    polys = []
    for i in range(npoly):
        s = b.read('MPoly', o + i * psz); polys.append((s['loopstart'], s['totloop'], s['mat_nr']))
    o = raw(m['mloopuv']); usz = b.layout['MLoopUV'][1]
    uvs = [st.unpack_from(E + '2f', b.data, o + i * usz) for i in range(nl)]
    names = []
    p = b.read('ListBase', m['vertex_group_names'][2])['first']
    while p:
        g = b.read('bDeformGroup', b.block_for(p)[5]); names.append(g['name']); p = g['next']
    o = raw(m['dvert']); dsz = b.layout['MDeformVert'][1]
    weights = []
    for i in range(nv):
        s = b.read('MDeformVert', o + i * dsz); ws = []
        if s['totweight'] and s['dw']:
            wo = raw(s['dw']); wsz = b.layout['MDeformWeight'][1]
            for j in range(s['totweight']):
                w = b.read('MDeformWeight', wo + j * wsz); ws.append((w['def_nr'], w['weight']))
        weights.append(ws)
    o = raw(m['mat']); mats = []
    for i in range(m['totcol']):
        ptr = st.unpack_from(E + 'Q', b.data, o + i * 8)[0]
        mats.append(b.read('Material', b.block_for(ptr)[5]))
    return dict(verts=verts, loops=loops, polys=polys, uvs=uvs, groups=names, weights=weights, mats=mats)

def material_images(b, mat):
    """Name of the image texture node used by a material (or None)."""
    imgs = {}
    for blk in b.blocks_of('IM'):
        im = b.read('Image', blk[5]); imgs[blk[2]] = idname(b, im['id'])
    if not mat['nodetree']: return None
    nt = b.read('bNodeTree', b.block_for(mat['nodetree'])[5])
    p = b.read('ListBase', nt['nodes'][2])['first']
    while p:
        n = b.read('bNode', b.block_for(p)[5])
        if n['idname'] == 'ShaderNodeTexImage' and n['id']: return imgs.get(n['id'])
        p = n['next']
    return None

def packed_images(b):
    """image file name -> bytes"""
    psz = b.layout['PackedFile'][1]; packed = {}
    for blk in b.blocks:
        if b.structs[blk[3]][0] == 'PackedFile':
            for i in range(blk[4]):
                pf = b.read('PackedFile', blk[5] + i * psz)
                db = b.block_for(pf['data'])
                if db: packed[blk[2] + i * psz] = b.data[db[5]:db[5] + pf['size']]
    ipsz = b.layout['ImagePackedFile'][1]; out = {}
    for blk in b.blocks:
        if b.structs[blk[3]][0] == 'ImagePackedFile':
            for i in range(blk[4]):
                s = b.read('ImagePackedFile', blk[5] + i * ipsz)
                if s['packedfile'] in packed:
                    out[os.path.basename(s['filepath'].replace('\\', '/'))] = packed[s['packedfile']]
    return out

def build(blend_path, out_path):
    b = Blend(blend_path)
    bones_raw = read_bones(b)
    ordered = []  # parent before child
    pending = list(bones_raw.items())
    placed = {}
    while pending:
        rest = []
        for ptr, s in pending:
            if s['parent'] == 0 or s['parent'] in placed:
                placed[ptr] = len(ordered); ordered.append((ptr, s))
            else: rest.append((ptr, s))
        assert len(rest) < len(pending); pending = rest
    jnames = [BONE_NAMES[s['name']] for _, s in ordered]
    jpos = [np.array(conv(s['arm_head']), float) for _, s in ordered]
    jparent = [placed[s['parent']] if s['parent'] else -1 for _, s in ordered]
    gname_to_joint = {s['name']: i for i, (_, s) in enumerate(ordered)}

    mesh = read_mesh(b)
    images = packed_images(b)

    # ---- per-loop vertices (flat shaded, faceted like the original)
    P, N, UV, J, W = [], [], [], [], []
    tris_by_mat = {}
    V = np.array([conv(v) for v in mesh['verts']], float)
    def skin(vi):
        ws = {}
        for gi, w in mesh['weights'][vi]:
            nm = mesh['groups'][gi]
            if nm in gname_to_joint and w > 0: ws[gname_to_joint[nm]] = ws.get(gname_to_joint[nm], 0) + w
        if not ws: ws = {0: 1.0}
        top = sorted(ws.items(), key=lambda kv: -kv[1])[:4]
        tot = sum(w for _, w in top)
        top = [(j, w / tot) for j, w in top] + [(0, 0.0)] * (4 - len(top))
        return top
    skin_cache = {}
    for ls, n, mi in mesh['polys']:
        assert n == 3
        idx = [mesh['loops'][ls + k] for k in range(3)]
        a, bb, c = V[idx[0]], V[idx[1]], V[idx[2]]
        nrm = np.cross(bb - a, c - a); L = np.linalg.norm(nrm); nrm = nrm / L if L > 1e-12 else np.array([0, 1, 0.])
        base = len(P)
        for k in range(3):
            vi = idx[k]; P.append(V[vi]); N.append(nrm)
            u, v = mesh['uvs'][ls + k]; UV.append((u, 1.0 - v))
            if vi not in skin_cache: skin_cache[vi] = skin(vi)
            s = skin_cache[vi]; J.append([x[0] for x in s]); W.append([x[1] for x in s])
        tris_by_mat.setdefault(mi, []).extend([base, base + 1, base + 2])
    P = np.array(P, np.float32); N = np.array(N, np.float32); UV = np.array(UV, np.float32)
    J = np.array(J, np.uint8); W = np.array(W, np.float32)

    # ---- binary buffer
    blob = bytearray(); views = []; accs = []
    def add_view(data, target=None):
        while len(blob) % 4: blob.append(0)
        views.append(dict(buffer=0, byteOffset=len(blob), byteLength=len(data), **({'target': target} if target else {})))
        blob.extend(data); return len(views) - 1
    def add_acc(arr, ctype, atype, target=None, minmax=False):
        vi = add_view(arr.tobytes(), target)
        a = dict(bufferView=vi, componentType=ctype, count=int(len(arr)), type=atype)
        if minmax: a['min'] = arr.min(0).tolist(); a['max'] = arr.max(0).tolist()
        accs.append(a); return len(accs) - 1
    FLOAT, UBYTE, UINT = 5126, 5121, 5125
    a_pos = add_acc(P, FLOAT, 'VEC3', 34962, True)
    a_nrm = add_acc(N, FLOAT, 'VEC3', 34962)
    a_uv = add_acc(UV, FLOAT, 'VEC2', 34962)
    a_j = add_acc(J, UBYTE, 'VEC4', 34962)
    a_w = add_acc(W, FLOAT, 'VEC4', 34962)
    # inverse bind matrices (pure translations), column-major
    ibm = np.zeros((len(jpos), 16), np.float32)
    for i, p in enumerate(jpos):
        m = np.eye(4, dtype=np.float32); m[:3, 3] = -p; ibm[i] = m.T.reshape(16)
    a_ibm = add_acc(ibm.reshape(-1, 16), FLOAT, 'MAT4')

    # ---- materials / images / textures
    gl_images, gl_textures, gl_materials, prims = [], [], [], []
    for mi, tri in sorted(tris_by_mat.items()):
        mat = mesh['mats'][mi]; mname = idname(b, mat['id']); img = material_images(b, mat)
        role = {'lightfur.png': 'fur', 'lava.png': 'fur', 'dirtstones.png': 'fur',
                'Download (1).jpg': 'face', 'header.jpg': 'belly'}.get(img, 'fur')
        gm = {'name': 'monke_' + role, 'pbrMetallicRoughness': {'metallicFactor': 0.0, 'roughnessFactor': 1.0}}
        if role == 'belly':
            gm['pbrMetallicRoughness']['baseColorFactor'] = [0.78, 0.78, 0.78, 1.0]
        else:
            data = images[img]
            mime = 'image/png' if data[:4] == b'\x89PNG' else 'image/jpeg'
            gl_images.append({'bufferView': add_view(data), 'mimeType': mime, 'name': img})
            gl_textures.append({'sampler': 0, 'source': len(gl_images) - 1})
            gm['pbrMetallicRoughness']['baseColorTexture'] = {'index': len(gl_textures) - 1}
        gl_materials.append(gm)
        ia = add_acc(np.array(tri, np.uint32), UINT, 'SCALAR', 34963)
        prims.append({'attributes': {'POSITION': a_pos, 'NORMAL': a_nrm, 'TEXCOORD_0': a_uv, 'JOINTS_0': a_j, 'WEIGHTS_0': a_w},
                      'indices': ia, 'material': len(gl_materials) - 1})

    # ---- nodes
    nodes = [{'name': 'MonkeMesh', 'mesh': 0, 'skin': 0}]
    joint_node = {}
    for i, nm in enumerate(jnames):
        t = (jpos[i] - (jpos[jparent[i]] if jparent[i] >= 0 else 0)).tolist()
        nodes.append({'name': nm, 'translation': [float(x) for x in t]}); joint_node[i] = len(nodes) - 1
    for i, p in enumerate(jparent):
        if p >= 0: nodes[joint_node[p]].setdefault('children', []).append(joint_node[i])
    root_joint = joint_node[jparent.index(-1)]
    gltf = {
        'asset': {'version': '2.0', 'generator': 'blend_to_glb.py'},
        'scene': 0, 'scenes': [{'name': 'Monke', 'nodes': [0, root_joint]}],
        'nodes': nodes, 'meshes': [{'name': 'MonkeBody', 'primitives': prims}],
        'skins': [{'name': 'MonkeSkin', 'joints': [joint_node[i] for i in range(len(jnames))],
                   'inverseBindMatrices': a_ibm, 'skeleton': root_joint}],
        'materials': gl_materials, 'textures': gl_textures, 'images': gl_images,
        'samplers': [{'magFilter': 9729, 'minFilter': 9987, 'wrapS': 10497, 'wrapT': 10497}],
        'accessors': accs, 'bufferViews': views, 'buffers': [{'byteLength': len(blob)}],
    }
    js = json.dumps(gltf, separators=(',', ':')).encode()
    while len(js) % 4: js += b' '
    while len(blob) % 4: blob.append(0)
    out = struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(blob))
    out += struct.pack('<II', len(js), 0x4E4F534A) + js + struct.pack('<II', len(blob), 0x004E4942) + bytes(blob)
    open(out_path, 'wb').write(out)
    print(f'{out_path}: {len(P)//3} tris, {len(jnames)} bones, {len(out)//1024} KB, materials={[m["name"] for m in gl_materials]}')
    return gltf, P, N, UV, jnames, jpos

if __name__ == '__main__':
    build(sys.argv[1], sys.argv[2])
