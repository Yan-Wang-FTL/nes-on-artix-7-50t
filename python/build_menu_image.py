#!/usr/bin/env python3
"""Pack python/roms/*.nes into a raw menu-first Nexys A7 card image.
Run from the repository root or save the script in the project's python folder.
Use with apply_menu_boot.py. Only local files are read. No physical card writes.
"""
import argparse
from pathlib import Path
import struct
import unicodedata
import zlib

SAVE = 65536
SLOT = 2 * 1024 * 1024
MAGIC = b'NES\x1a'
# Five columns, low bit at the top. One ASCII code per NES background tile.
GLYPHS = dict(zip("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-.:/()+!?>_&'", """
7e1111117e 7f49494936 3e41414122 7f4141221c 7f49494941 7f09090901
3e41495172 7f0808087f 00417f4100 2040413f01 7f08142241 7f40404040
7f020c027f 7f0408107f 3e4141413e 7f09090906 3e4151215e 7f09192946
4649494931 01017f0101 3f4040403f 1f2040201f 3f4038403f 6314081463
0304780403 6151494543 3e5149453e 00427f4000 4261514946 2141454b31
1814127f10 2745454539 3c4a494930 0171090503 3649494936 064949291e
0808080808 0060600000 0036360000 2010080402 001c224100 0041221c00
08083e0808 00005f0000 0201510906 0041221408 4040404040 3649552250 0000030000
""".split()))



GLYPHS.update(zip('abcdefghijklmnopqrstuvwxyz', """
2054545478 7f48444438 3844444420 384444487f 3854545418 087e090102
0c5252523e 7f08040478 00447d4000 2040443d00 7f10284400 00417f4000
7c04180478 7c08040478 3844444438 7c14141408 081414187c 7c08040408
4854545420 043f444020 3c4040207c 1c2040201c 3c4030403c 4428102844
0c5050503c 4464544c44
""".split()))
GLYPHS.update(dict(zip('[],#%@~=;$^{}', """
007f414100 0041417f00 0050300000 147f147f14 2313086462 324979413e
0804081008 1414141414 0056360000 244a7f5224 0402010204 0008364100 0041360800
""".split())))


def artwork(names, font_path):
    data = bytearray(1024)
    tiles = bytearray(8192)
    for char,glyph in GLYPHS.items():
        for y in range(7):
            tiles[ord(char)*16+y] = sum(((b >> y) & 1) << (6-x)
                                       for x,b in enumerate(bytes.fromhex(glyph)))
    def put(y,x,text):
        data[y*32+x:y*32+x+len(text)] = text.encode('ascii')
    put(2,3,'NEXYS / GAME SELECT')
    # Slot zero holds the menu, leaving 255 slots for games.
    counter = f'{len(names)}/255'
    put(2, max(23, 29-len(counter)), counter)
    put(3,3,'-'*26)
    put(24,3,'-'*26)
    put(25,3,'UP/DOWN MOVE    L/R PAGE')
    put(26,3,'A OR START      PLAY')
    for i in range(64):
        data[960+i] = 0x55 if i<8 else 0xaa if i>=48 else 0
    custom = {}
    free = iter(i for i in range(1,256) if i!=32 and chr(i) not in GLYPHS)
    face = None
    def raster(ch):
        nonlocal face
        if ch in custom:
            return custom[ch]
        if face is None:
            try:
                from PIL import ImageFont
            except ImportError:
                raise ValueError('Non-ASCII names require Pillow: uv run --with pillow python build_menu_image.py')
            candidates = [font_path] if font_path else [
                'C:/Windows/Fonts/msyh.ttc','/mnt/c/Windows/Fonts/msyh.ttc',
                '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
                '/System/Library/Fonts/PingFang.ttc']
            path = next((p for p in candidates if Path(p).is_file()),None)
            if not path:
                raise ValueError('Supply a CJK TrueType font with --font FILE')
            face = ImageFont.truetype(str(path),15)
        from PIL import Image, ImageDraw
        if bytes(face.getmask(ch)) == bytes(face.getmask(chr(0x10ffff))):
            raise ValueError(f'Font does not contain {ch!r}')
        canvas = Image.new('L',(16,16))
        x,y,r,b = face.getbbox(ch)
        ImageDraw.Draw(canvas).text(((16-r-x)//2,(16-b-y)//2),ch,font=face,fill=255)
        ids=[]
        for dy in (0,8):
            for dx in (0,8):
                i=next(free,None)
                if i is None:
                    raise ValueError('Too many unique custom glyphs for the menu pattern table')
                ids.append(i)
                for row in range(8):
                    tiles[16*i+row] = sum((canvas.getpixel((dx+k,dy+row))>=96) << (7-k) for k in range(8))
        custom[ch]=ids
        return ids
    pages = bytearray(512*((len(names)+7)//8))
    for row,name in enumerate(names):
        start=row*64+5
        if all(ch in GLYPHS or ch==' ' for ch in name):
            if len(name)>48:
                raise ValueError(f'Title exceeds 48 characters: {name}')
            for j,ch in enumerate(name):
                pages[start+j%24+32*(j//24)]=ord(ch)
        else:
            col=0
            for ch in name:
                small=ch in GLYPHS or ch==' '
                if col+(1 if small else 2)>24:
                    raise ValueError(f'Mixed title exceeds 24 columns (CJK uses two): {name}')
                if small:
                    pages[start+col]=ord(ch)
                    col+=1
                else:
                    a,b,c,d=raster(ch)
                    pages[start+col:start+col+2]=bytes([a,b])
                    pages[start+col+32:start+col+34]=bytes([c,d])
                    col+=2
    return data,pages,tiles


def program(count):
    # Minimal 6502 emitter. Code at $8000, page data at $8400, vectors at $FFFA.
    code, labels, refs = bytearray(), {}, []
    def emit(*values):
        code.extend(values)
    def mark(name):
        labels[name] = 0x8000 + len(code)
    def jump(op, name):
        emit(op)
        refs.append((len(code), name, op in (0x20, 0x4c)))
        emit(0, 0) if op in (0x20, 0x4c) else emit(0)
    def call(name):
        jump(0x20, name)
    def store(addr, value):
        emit(0xa9, value, 0x8d, addr & 255, addr >> 8)

    # ZP: 0 selection, 1 previous buttons, 2 current, 3 edges, 4:5 page pointer,
    # 6 old selection. Input matches the FPGA bridge's LSB-first button order.
    emit(0x78,0xd8,0xa2,0xff,0x9a,0xe8)  # SEI, CLD, stack, X=0
    emit(0x8e,0,0x20,0x8e,1,0x20,0x8e,0x10,0x40)
    store(0x4017,0x40)
    emit(0x2c,2,0x20)
    call('blank')
    call('blank')
    emit(0xa9,0,0x85,0,0x85,4,0x85,7,0xa9,255,0x85,1)
    store(0x2006,0x3f)
    store(0x2006,0)
    emit(0xa2,0)
    mark('pal')
    emit(0xbd,0,0x83,0x8d,7,0x20,0xe8,0xe0,16)
    jump(0xd0,'pal')
    # Load the fixed frame once. Each subsequent page replaces 16 rows.
    store(0x2006,0x20)
    store(0x2006,0)
    emit(0xa9,0x84,0x85,5)
    emit(0xa2,4,0xa0,0)
    mark('copy')
    emit(0xb1,4,0x8d,7,0x20,0xc8)
    jump(0xd0,'copy')
    emit(0xe6,5,0xca)
    jump(0xd0,'copy')
    mark('draw')
    store(0x2001,0)
    store(0x2006,0x20)
    store(0x2006,0xc0)
    emit(0xa5,0,0x29,0xf8,0x4a,0x4a,0x18,0x69,0x88,0x85,5)
    emit(0xa2,2,0xa0,0)
    mark('page')
    emit(0xb1,4,0x8d,7,0x20,0xc8)
    jump(0xd0,'page')
    emit(0xe6,5,0xca)
    jump(0xd0,'page')
    emit(0x2c,2,0x20)
    call('blank')
    mark('cursor')
    emit(0xa5,0)
    call('address')
    store(0x2007,ord('>'))
    store(0x2005,0)
    store(0x2005,0)
    store(0x2001,0x0a)
    mark('frame')
    call('blank')
    emit(0xa5,7)
    jump(0xf0,'poll')
    emit(0xc6,7)
    jump(0xd0,'poll')
    emit(0xa2,26)
    call('message')
    mark('poll')
    store(0x4016,1)
    store(0x4016,0)
    emit(0xa2,8)
    mark('read')
    emit(0xad,0x16,0x40,0x4a,0x66,2,0xca)
    jump(0xd0,'read')
    emit(0xa5,1,0x49,255,0x25,2,0x85,3,0xa5,2,0x85,1)
    emit(0xa5,0,0x85,6,0xa5,3,0x29,9)
    jump(0xd0,'launch')
    for mask, amount in [(16,-1),(32,1),(64,-8),(128,8)]:
        label = 'skip'+str(mask)
        emit(0xa5,3,0x29,mask)
        jump(0xf0,label)
        emit(0xa5,0)
        if amount < 0:
            emit(0x38,0xe9,-amount)
            jump(0xb0,'move')
            emit(0xa9,0)
        else:
            emit(0x18,0x69,amount)
            jump(0xb0,label+'end')
            emit(0xc9,count)
            jump(0x90,'move')
            mark(label+'end')
            emit(0xa9,count-1)
        jump(0x4c,'move')
        mark(label)
    jump(0x4c,'frame')
    mark('launch')
    # The top level accepts this key and a one-based slot in menu mode only.
    store(0xf5a0,0xa5)
    store(0xf5a1,0x5a)
    emit(0xa5,0,0x18,0x69,1,0x8d,0xa2,0xf5)
    # The FPGA restarts here. A standalone NROM emulator keeps running.
    call('blank')
    emit(0xa9,90,0x85,7,0xa2,0)
    call('message')
    jump(0x4c,'frame')
    mark('move')
    emit(0x85,0,0x45,6,0x29,0xf8)
    jump(0xf0,'same')
    jump(0x4c,'draw')
    mark('same')
    emit(0xa5,6)
    call('address')
    store(0x2007,0)
    jump(0x4c,'cursor')
    mark('address')
    # PPU address = $2000 + (6 + 2 * row) * 32 + 3
    emit(0x29,7,0x0a,0x18,0x69,6,0xaa,0x4a,0x4a,0x4a,0x09,0x20,0x8d,6,0x20)
    emit(0x8a,0x0a,0x0a,0x0a,0x0a,0x0a,0x09,3,0x8d,6,0x20,0x60)
    mark('blank')
    emit(0x2c,2,0x20)
    jump(0x10,'blank')
    emit(0x60)
    # Copy 26 tiles from $8310 + X to nametable row 26, then restore scroll.
    mark('message')
    store(0x2006,0x23)
    store(0x2006,0x43)
    emit(0xa0,26)
    mark('copy_message')
    emit(0xbd,0x10,0x83,0x8d,7,0x20,0xe8,0x88)
    jump(0xd0,'copy_message')
    store(0x2005,0)
    store(0x2005,0)
    emit(0x60)
    mark('irq')
    emit(0x40)
    for pos,name,absolute in refs:
        if absolute:
            struct.pack_into('<H',code,pos,labels[name])
        else:
            struct.pack_into('b',code,pos,labels[name]-0x8000-pos-1)
    assert len(code) < 0x300
    return code, labels['irq']


def menu(names, font_path=None):
    prg = bytearray(32768)
    code, irq = program(len(names))
    prg[:len(code)] = code
    prg[0x300:0x310] = bytes.fromhex('0F 30 21 11 0F 2C 21 11 0F 28 21 11 0F 30 21 11')
    frame,pages,tiles = artwork(names,font_path)
    prg[0x310:0x32a] = b'SELECTED - FPGA REQUIRED'.ljust(26)
    prg[0x32a:0x344] = frame[26*32+3:26*32+29]
    prg[0x400:0x800] = frame
    prg[0x800:0x800+len(pages)] = pages
    struct.pack_into('<HHH',prg,32762,irq,0x8000,irq)
    return MAGIC + bytes([2,1]) + bytes(10) + prg + tiles


def game(path):
    if not path.is_file() or not 16 <= path.stat().st_size <= SLOT-SAVE:
        raise ValueError(f'{path}: missing or invalid file size')
    data = path.read_bytes()
    if data[:4] != MAGIC or data[6] & 4 or data[7] & 15:
        raise ValueError(f'{path}: expected trainer-free iNES 1.0')
    mapper = (data[6] >> 4) | (data[7] & 240)
    if mapper not in (0,1,2,3,4,7,199):
        raise ValueError(f'{path}: unsupported mapper {mapper}, check your ROM header')
    if data[6] & 8:
        raise ValueError(f'{path}: four-screen mirroring unsupported')
    if not 1 <= data[4] <= 64 or data[5] > 32:
        raise ValueError(f'{path}: PRG or CHR outside board limits')
    expected = 16 + 16384*data[4] + 8192*data[5]
    # Ignore only text padding beyond the declared PRG and CHR payload.
    if len(data) > expected and not data[expected:].strip(b' \r\n'):
        print(f'{path.name}: ignoring {len(data)-expected} trailing padding bytes in image only')
        data = data[:expected]
    if len(data) != expected:
        raise ValueError(f'{path}: length does not match header')
    return path.stem,data


def arrange(games,base):
    # Keep saved games in their original slots, even when filenames sort differently.
    ordered = [None]*len(games)
    saves = [bytes(SAVE)]*(len(games)+1)
    if base:
        size = base.stat().st_size
        if not base.is_file() or size%SLOT or not SLOT <= size <= 256*SLOT:
            raise ValueError('Base must be a backup of 1-256 whole 2 MiB slots')
        with base.open('rb') as f:
            for slot in range(size//SLOT):
                block = f.read(SLOT)
                if len(block)!=SLOT:
                    raise ValueError('Short read from backup')
                save = block[-SAVE:]
                if not any(save):
                    continue
                if slot==0 or slot>len(ordered):
                    raise ValueError(f'Slot {slot} has nonzero save data and cannot be reused safely')
                matches=[i for i,(_,rom) in enumerate(games) if block.startswith(rom)]
                if len(matches)!=1:
                    raise ValueError(f'Slot {slot}: saved ROM is missing, changed or ambiguous')
                ordered[slot-1]=games.pop(matches[0])
                saves[slot]=save
                print(f'Preserving slot {slot}: {ordered[slot-1][0]}')
    remaining=iter(games)
    return [g or next(remaining) for g in ordered],saves


def build(args):
    files=sorted((p for p in args.roms.iterdir() if p.is_file() and p.suffix.lower()=='.nes'),
                 key=lambda p:(unicodedata.normalize('NFC',p.name).casefold(),p.name))
    if not 1<=len(files)<=255:
        raise ValueError(f'Expected 1-255 .nes files in {args.roms}, found {len(files)}')
    games,errors=[],[]
    for path in files:
        try:
            games.append(game(path))
        except (OSError,ValueError) as exc:
            errors.append(str(exc))
    if errors:
        raise ValueError('\n'.join(errors))
    games,saves=arrange(games,args.base)
    names=[name for name,_ in games]
    if len(set(names))!=len(names):
        raise ValueError('Duplicate titles. Rename the conflicting files.')
    launcher=menu(names,args.font)
    items=[('NES MENU',launcher)]+games
    for slot,(name,rom) in enumerate(items):
        print(f'{slot:3}  LBA {slot*4096:7}  mapper {(rom[7]&240)|(rom[6]>>4):3}  {zlib.crc32(rom):08X}  {name}')
    print(f'{len(items)*2} MiB total. No physical card access.')
    if args.check:
        print('Validation passed. No files written.')
        return
    if args.output.suffix.lower()!='.img':
        raise ValueError('Choose an .img output')
    outputs=[args.output]
    if args.menu_out:
        if args.menu_out.suffix.lower()!='.nes' or args.menu_out.resolve().parent==args.roms.resolve():
            raise ValueError('Export the menu as .nes outside the input folder')
        outputs.append(args.menu_out)
    for p in outputs:
        if p.exists() or p.is_symlink() or not p.parent.is_dir():
            raise ValueError(f'Choose a new filename in an existing folder: {p}')
    def block(i):
        return items[i][1].ljust(SLOT-SAVE,b'\0')+saves[i]
    with args.output.open('xb') as f:
        for i in range(len(items)):
            f.write(block(i))
    with args.output.open('rb') as f:
        for i in range(len(items)):
            if f.read(SLOT)!=block(i):
                raise ValueError(f'Readback failed at slot {i}')
    if args.menu_out:
        with args.menu_out.open('xb') as f:
            f.write(launcher)
    print('Verified',args.output)
    if not args.base:
        print('New save areas are blank. Back up your card before flashing.')


if __name__=='__main__':
    here=Path(__file__).resolve().parent
    folder=here if here.name.lower()=='python' else Path.cwd()/'python'
    parser=argparse.ArgumentParser(description=__doc__,formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--roms',type=Path,default=folder/'roms')
    parser.add_argument('-o','--output',type=Path,default=Path('games.img'))
    parser.add_argument('--menu-out',type=Path,help='also export just the menu as a .nes file')
    parser.add_argument('--font',type=Path,help='local font for non-ASCII titles')
    parser.add_argument('--check',action='store_true',help='validate in memory only')
    parser.add_argument('--base',type=Path,help='reuse save areas from a matching raw slot backup')
    try:
        build(parser.parse_args())
    except (OSError,ValueError) as exc:
        parser.error(str(exc))
