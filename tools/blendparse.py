import struct, collections

class Blend:
    def __init__(self, path):
        d = open(path,'rb').read()
        assert d[:7]==b'BLENDER'
        self.ptr = 8 if d[7:8]==b'-' else 4
        self.end = '<' if d[8:9]==b'v' else '>'
        self.version = d[9:12].decode()
        self.data = d
        self.blocks = []        # (code, size, oldptr, sdna, count, offset)
        self.by_ptr = {}
        pos = 12
        hdr = struct.Struct(self.end + '4sIQII') if self.ptr==8 else struct.Struct(self.end+'4sIIII')
        while pos < len(d):
            code, size, old, sdna, count = hdr.unpack_from(d, pos)
            pos += hdr.size
            code = code.rstrip(b'\0').decode('latin1')
            self.blocks.append((code,size,old,sdna,count,pos))
            if old: self.by_ptr[old] = len(self.blocks)-1
            pos += size
            if code=='ENDB': break
        self._parse_dna()

    def _parse_dna(self):
        d=self.data
        blk=[b for b in self.blocks if b[0]=='DNA1'][0]
        p=blk[5]
        assert d[p:p+4]==b'SDNA'; p+=4
        assert d[p:p+4]==b'NAME'; p+=4
        n=struct.unpack_from(self.end+'I',d,p)[0]; p+=4
        names=[]
        for _ in range(n):
            e=d.index(b'\0',p); names.append(d[p:e].decode()); p=e+1
        p=(p+3)&~3
        assert d[p:p+4]==b'TYPE'; p+=4
        n=struct.unpack_from(self.end+'I',d,p)[0]; p+=4
        types=[]
        for _ in range(n):
            e=d.index(b'\0',p); types.append(d[p:e].decode()); p=e+1
        p=(p+3)&~3
        assert d[p:p+4]==b'TLEN'; p+=4
        tlen=list(struct.unpack_from(self.end+'%dH'%n,d,p)); p+=2*n
        p=(p+3)&~3
        assert d[p:p+4]==b'STRC'; p+=4
        ns=struct.unpack_from(self.end+'I',d,p)[0]; p+=4
        structs=[]
        for _ in range(ns):
            t,nf=struct.unpack_from(self.end+'HH',d,p); p+=4
            fields=[]
            for _ in range(nf):
                ft,fn=struct.unpack_from(self.end+'HH',d,p); p+=4
                fields.append((types[ft],names[fn],ft))
            structs.append((types[t],fields))
        self.types=types; self.tlen=tlen; self.structs=structs
        self.sname={s[0]:i for i,s in enumerate(structs)}
        self.tsize={t:l for t,l in zip(types,tlen)}
        # layouts
        self.layout={}
        for sname,fields in structs:
            off=0; lay=[]
            for ft,fn,_ in fields:
                isptr = fn.startswith('*') or fn.startswith('(*')
                arr=1
                base=fn.lstrip('*')
                if '[' in base:
                    dims=[int(x.rstrip(']')) for x in base.split('[')[1:]]
                    for x in dims: arr*=x
                    base=base.split('[')[0]
                if fn.startswith('(*'):
                    base=fn[2:fn.index(')')]; isptr=True
                size = self.ptr if isptr else self.tsize[ft]
                lay.append((base,ft,isptr,arr,off,size))
                off+=size*arr
            self.layout[sname]=(lay,off)

    def read(self, sname, offset):
        lay,_=self.layout[sname]
        out={}
        d=self.data
        for base,ft,isptr,arr,off,size in lay:
            o=offset+off
            if isptr:
                fmt='Q' if self.ptr==8 else 'I'
                if arr==1: out[base]=struct.unpack_from(self.end+fmt,d,o)[0]
                else: out[base]=list(struct.unpack_from(self.end+'%d%s'%(arr,fmt),d,o))
            else:
                tn=ft
                prim={'char':'b','uchar':'B','short':'h','ushort':'H','int':'i','float':'f','double':'d','int64_t':'q','uint64_t':'Q'}
                if tn in prim:
                    if tn=='char' and arr>1:
                        raw=d[o:o+arr]; out[base]=raw.split(b'\0')[0].decode('latin1')
                    else:
                        v=struct.unpack_from(self.end+'%d%s'%(arr,prim[tn]),d,o)
                        out[base]=v[0] if arr==1 else list(v)
                else:
                    out[base]=('struct',tn,o)
        return out

    def blocks_of(self, code):
        return [b for b in self.blocks if b[0]==code]

    def struct_name_of(self, b):
        return self.structs[b[3]][0]

    def block_for(self, ptr):
        i=self.by_ptr.get(ptr)
        return None if i is None else self.blocks[i]
