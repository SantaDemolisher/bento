#!/usr/bin/python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Local, non-destructive conversion service. JSON in argv / JSON on stdout."""
import argparse, csv, ctypes, errno, fcntl, hashlib, json, os, plistlib, shutil, signal, subprocess, sys, tarfile, tempfile, time, zipfile
from pathlib import Path, PurePosixPath

HOME = Path.home()
ACTIVE = None

def tool(*paths):
    return next((str(p) for p in paths if p and Path(p).is_file()), None)

MAGICK=tool('/opt/homebrew/bin/magick','/usr/local/bin/magick')
FFMPEG=tool('/opt/homebrew/bin/ffmpeg','/usr/local/bin/ffmpeg')
FFPROBE=tool('/opt/homebrew/bin/ffprobe','/usr/local/bin/ffprobe')
PANDOC=tool('/opt/homebrew/bin/pandoc','/usr/local/bin/pandoc')
SOFFICE=tool('/Applications/LibreOffice.app/Contents/MacOS/soffice', HOME/'Library/Application Support/File Converter/LibreOfficeDev.app/Contents/MacOS/soffice')
CALIBRE=tool('/Applications/calibre.app/Contents/MacOS/ebook-convert')
PDFTOPPM=tool('/opt/homebrew/bin/pdftoppm','/usr/local/bin/pdftoppm')
PDFTOTEXT=tool('/opt/homebrew/bin/pdftotext','/usr/local/bin/pdftotext')

IMAGES=set('jpg jpeg png heic heif avif webp tif tiff bmp gif ico icns jp2 jxl psd psb tga exr hdr dng cr2 cr3 nef arw raf orf rw2 pef ppm pgm pbm pnm svg eps ai'.split())
VIDEOS=set('mp4 mov m4v mkv avi webm flv wmv mpg mpeg m2v ts mts m2ts 3gp 3g2 vob ogv mxf'.split())
AUDIO=set('mp3 wav aiff aif flac alac m4a aac ogg opus wma amr ape ac3 aiff aifc caf au'.split())
DOCS=set('doc docx docm dot dotx odt ott rtf txt html htm pages wpd wps abw fodt sxw'.split())
SHEETS=set('xls xlsx xlsm xlsb ods ots numbers csv tsv fods xlt xltx'.split())
SLIDES=set('ppt pptx pptm pps ppsx odp otp key pot potx fodp'.split())
EBOOKS=set('epub mobi azw azw3 fb2 lit lrf pdb prc rb tcr snb'.split())
AIRDROP_PHOTOS={'heic','heif','png','tif','tiff','bmp','webp','gif','avif','dng'}
AIRDROP_VIDEOS={'mov','m4v','avi','mkv','webm','3gp','mts','m2ts'}
ARCHIVES={'zip','tar','tar.gz','tgz','tar.bz2','tbz2','tar.xz','txz'}
MARKUP={'md','markdown','rst','tex','org'}
DATA={'json','plist','jsonl','ndjson'}
SUBTITLES={'srt','vtt','ass','ssa','sub'}

def ext(p):
    n=p.name.lower()
    return next((e for e in ['tar.gz','tar.bz2','tar.xz'] if n.endswith('.'+e)), p.suffix.lower().lstrip('.'))

def category(p):
    e=ext(p)
    if p.is_dir(): return 'Folder'
    if e=='pdf': return 'PDF'
    for exts,label in [(IMAGES,'Image'),(VIDEOS,'Video'),(AUDIO,'Audio'),(DOCS,'Document'),(SHEETS,'Spreadsheet'),(SLIDES,'Presentation'),(EBOOKS,'Ebook'),(ARCHIVES,'Archive'),(MARKUP,'Markup'),(DATA,'Data'),(SUBTITLES,'Subtitles')]:
        if e in exts: return label
    return 'Other'

def choice(id,label,note=''):
    return {'id':id,'label':label,'note':note}

def inspect(p):
    if not p.exists(): raise ValueError('This file is no longer available.')
    c=category(p); e=ext(p); options=[]
    def add(id,label,note=''): options.append(choice(id,label,note))
    if c=='Subtitles' and FFMPEG:
        for target,label in [('srt','SubRip subtitles'),('vtt','WebVTT subtitles'),('ass','ASS subtitles')]:
            if target!=e: add('subtitle_'+target,label,'Converts text subtitles. Styling may change; bitmap subtitles need OCR and are not supported.')
    if c=='Image' and MAGICK:
        for target,label,note in [('jpg','JPG image','Flattens transparency onto white; uses the first frame or layer.'),('png','PNG image','Lossless image; uses the first frame or layer.'),('webp','WebP image','Keeps transparency; uses the first frame or layer.'),('tiff','TIFF image','Lossless image; uses the first frame or layer.'),('heic','HEIC image','Compact photo format; uses the first frame or layer.'),('avif','AVIF image','Compact image format; encoding can take longer.'),('bmp','BMP image','Large, uncompressed image; transparency may change.'),('ico','ICO icon','Creates icon sizes up to 256 pixels.'),('pdf','PDF document','Places the first frame or flattened layer into a PDF.')]:
            if target!=e and not (e=='jpeg' and target=='jpg'): add('image_'+target,label,note)
    if c in ('Video','Audio') and FFMPEG and FFPROBE:
        if c=='Video':
            for target,label in [('mp4','MP4 video'),('mov','MOV video'),('mkv','MKV video'),('webm','WebM video')]:
                if target!=e: add('video_'+target,label,'Keeps compatible streams without recompressing when possible. Otherwise encodes video and audio; specialized tracks may not transfer.')
            add('video_gif','Animated GIF','Silent, 12 frames/sec and at most 720 pixels wide. GIF has limited colors and can produce large files.')
        for target,label in [('mp3','MP3 audio'),('m4a','M4A audio (AAC)'),('wav','WAV audio'),('flac','FLAC audio'),('aiff','AIFF audio'),('opus','Opus audio'),('ogg','Ogg Vorbis audio')]:
            if target!=e: add('audio_'+target,label,('Extracts the first audio track. ' if c=='Video' else '') + ('Lossless output; cannot restore detail absent from the original.' if target in ('wav','flac','aiff') else 'Uses high-quality audio encoding; re-encoding a lossy source can lose detail.'))
    if c in ('Document','Spreadsheet','Presentation') and SOFFICE:
        maps={'Document':[('pdf','PDF document'),('docx','Word document'),('odt','OpenDocument text'),('rtf','Rich text'),('txt','Plain text'),('html','HTML web page'),('epub','EPUB ebook')], 'Spreadsheet':[('pdf','PDF document'),('xlsx','Excel workbook'),('ods','OpenDocument spreadsheet'),('csv','CSV table'),('tsv','TSV table')], 'Presentation':[('pdf','PDF document'),('pptx','PowerPoint presentation'),('odp','OpenDocument presentation')]}
        for target,label in maps[c]:
            if target!=e:
                note='Fonts, layout, formulas, or unsupported features can change between formats. Macros are not preserved.'
                if target in ('csv','tsv'): note='Exports the first sheet only, as displayed values. Formatting, formulas, and other sheets are not retained.'
                if target=='txt': note='Keeps text only; removes layout, images, and formatting.'
                if target=='pdf': note='Preserves a fixed page layout. Check complex layouts and fonts after conversion.'
                add('office_'+target,label,note)
        if PDFTOPPM:
            add('office_png','PNG images — all pages','Renders every page or slide as an image. Multiple pages are saved in a folder.')
            add('office_jpg','JPG images — all pages','Renders every page or slide as an image. Multiple pages are saved in a folder.')
        if c=='Document' and PANDOC and e in ('docx','odt','html','htm','txt'):
            add('pandoc_md','Markdown document','Keeps document structure and text; page layout and some formatting will change.')
    if c=='Markup' and PANDOC:
        for target,label in [('html','HTML web page'),('docx','Word document'),('odt','OpenDocument text'),('epub','EPUB ebook'),('txt','Plain text'),('md','Markdown document'),('rtf','Rich text')]:
            if target!=e: add('pandoc_'+target,label,'Preserves semantic structure where supported. Custom commands and layout may not transfer.')
        if SOFFICE: add('markup_pdf','PDF document','Renders through a Word document; custom markup and layout may change.')
    if c=='PDF':
        if PDFTOPPM:
            add('pdf_png','PNG images — all pages','Creates one image per page, at 180 dpi (120 dpi for smaller files). Multiple pages are saved in a folder.')
            add('pdf_jpg','JPG images — all pages','Creates one image per page, at 180 dpi (120 dpi for smaller files). Multiple pages are saved in a folder.')
        if PDFTOTEXT: add('pdf_txt','Plain text','Extracts embedded text. Scanned pages require OCR and may produce no text.')
        if CALIBRE: add('ebook_docx','Word document — reflowed','Best-effort editable text, not a layout replica. Columns, tables, and scanned pages may not convert accurately.')
    if c=='Ebook' and CALIBRE:
        for target,label in [('epub','EPUB ebook'),('azw3','AZW3 ebook'),('mobi','MOBI ebook'),('pdf','PDF document'),('docx','Word document'),('txt','Plain text'),('rtf','Rich text')]:
            if target!=e: add('ebook_'+target,label,'Reflows book content. Layout can change; DRM-protected books cannot be converted.')
    if c=='Archive':
        for target,label in [('zip','ZIP archive'),('tar','TAR archive'),('tar.gz','Gzip TAR archive'),('tar.xz','XZ TAR archive')]:
            if target!=e: add('archive_'+target,label,'Preserves regular file contents and folders. Links, special files, and unsafe archive paths are rejected; extended metadata may not transfer.')
    if c=='Data':
        for target,label in [('json','JSON data'),('plist','XML property list'),('jsonl','JSON Lines'),('csv','CSV table')]:
            if target!=e: add('data_'+target,label,'CSV requires a flat list of objects; JSON Lines requires a list. Unsupported types are rejected rather than silently changed.')
    if e in ('csv','tsv'):
        add('table_json','JSON data','Uses the first row as field names; preserves cell values as strings. Duplicate or empty field names are rejected.')
    if c not in ('Archive',): add('pack_zip','ZIP archive — package original','Packages the original file or folder without changing its contents. This is compression, not a format conversion.')
    if e in ('html','htm'):
        for option in options:
            if option['id']!='pack_zip': option['note'] += ' Self-contained HTML works best; separately linked assets may not transfer.'
    return {'category':c,'formats':options,'message': ('No direct format conversion is available for this file type. You can package it in a ZIP archive.' if c in ('Other','Folder') else '')}

def stop(signum,frame):
    if ACTIVE:
        try: os.killpg(ACTIVE.pid,signal.SIGTERM)
        except ProcessLookupError: pass
    raise KeyboardInterrupt()
signal.signal(signal.SIGTERM,stop)
signal.signal(signal.SIGINT,stop)

def run(args, timeout=None, cwd=None):
    global ACTIVE
    env=dict(os.environ,PATH='/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin')
    with tempfile.TemporaryFile() as capture:
        ACTIVE=subprocess.Popen([str(x) for x in args],stdout=capture,stderr=capture,start_new_session=True,env=env,cwd=cwd)
        try:
            try:
                result=ACTIVE.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                os.killpg(ACTIVE.pid,signal.SIGKILL)
                ACTIVE.wait()
                raise RuntimeError("The conversion tool took too long to respond.")
        finally:
            ACTIVE=None
        capture.seek(0,2); size=capture.tell(); capture.seek(max(0,size-12000))
        output=capture.read().decode('utf-8',errors='replace')
    if result: raise RuntimeError(output.strip()[-2500:] or 'The conversion tool could not read or convert this file.')
    return output

def probe(p):
    fields = 'stream=index,codec_type,color_transfer:stream_disposition=attached_pic'
    return json.loads(run([FFPROBE, '-v', 'error', '-show_entries', fields, '-of', 'json', p],
                          timeout=30))

def office(p,target,stage):
    c=category(p)
    if target in ('txt','epub') and PANDOC:
        if ext(p) in ('docx','odt','html','htm'):
            run([PANDOC,p,'-t','plain' if target=='txt' else 'epub','-o',stage/(p.stem+'.'+target)],timeout=180)
        else:
            with tempfile.TemporaryDirectory(prefix='file-converter-text-') as textdir:
                folder=Path(textdir);office(p,'docx',folder)
                doc=next(folder.glob('*.docx'))
                run([PANDOC,doc,'-t','plain' if target=='txt' else 'epub','-o',stage/(p.stem+'.'+target)],timeout=180)
        return
    filters={'Document':{'pdf':'writer_pdf_Export','docx':'Office Open XML Text','odt':'writer8','rtf':'Rich Text Format','txt':'Text (encoded):UTF8','html':'HTML (StarWriter)','epub':'EPUB'},'Spreadsheet':{'pdf':'calc_pdf_Export','xlsx':'Calc MS Excel 2007 XML','ods':'calc8','csv':'Text - txt - csv (StarCalc):44,34,76,1,,0,false,true,true,false,false,0','tsv':'Text - txt - csv (StarCalc):9,34,76,1,,0,false,true,true,false,false,0'},'Presentation':{'pdf':'impress_pdf_Export','pptx':'Impress MS PowerPoint 2007 XML','odp':'impress8'}}
    with tempfile.TemporaryDirectory(prefix='file-converter-profile-') as profile:
        user=Path(profile)/'user';user.mkdir()
        local_input=Path(profile)/p.name
        shutil.copyfile(p,local_input)
        local_output=Path(profile)/'output';local_output.mkdir()
        (user/'registrymodifications.xcu').write_text('''<?xml version="1.0"?><oor:items xmlns:oor="http://openoffice.org/2001/registry"><item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="MacroSecurityLevel" oor:op="fuse"><value>3</value></prop></item><item oor:path="/org.openoffice.Office.Common/Load"><prop oor:name="UpdateDocMode" oor:op="fuse"><value>0</value></prop></item></oor:items>''')
        args=[SOFFICE,'-env:UserInstallation='+Path(profile).as_uri(),'--headless','--nologo','--nodefault','--norestore']
        if ext(p) in ('csv','tsv'): args+=['--infilter=Text - txt - csv (StarCalc):'+('9' if ext(p)=='tsv' else '44')+',34,76,1']
        run(args+['--convert-to',target+':'+filters[c][target],'--outdir',local_output,local_input],timeout=180)
        for result in local_output.iterdir():
            shutil.move(str(result),str(stage/result.name))

def media(p,target,kind,quality,out):
    info=probe(p); streams=info['streams']
    base=[FFMPEG,'-nostdin','-hide_banner','-loglevel','error','-y','-i',p]
    if kind=='audio':
        if not any(s.get('codec_type')=='audio' for s in streams): raise ValueError('This file has no audio track to extract.')
        codecs={'mp3':['-c:a','libmp3lame','-q:a','0' if quality=='best' else '4'],'m4a':['-c:a','aac','-b:a','256k' if quality=='best' else '128k'],'wav':['-c:a','pcm_s24le'],'flac':['-c:a','flac'],'aiff':['-c:a','pcm_s24be'],'opus':['-c:a','libopus','-b:a','192k' if quality=='best' else '96k'],'ogg':['-c:a','libvorbis','-q:a','8' if quality=='best' else '4']}
        run(base+['-map','0:a:0','-vn','-map_metadata','0']+codecs[target]+[out]); probe(out);return
    video=next((s for s in streams if s.get('codec_type')=='video' and not s.get('disposition',{}).get('attached_pic')),None)
    if not video: raise ValueError('This file has no video track.')
    stream = f"0:{video['index']}"
    if target == 'gif':
        filters = f'[{stream}]fps=12,scale=min(720\\,iw):-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse'
        run(base + ['-filter_complex', filters, '-an', out])
        return
    common=['-map',stream,'-map','0:a?','-map_metadata','0']
    if quality=='best':
        try:
            tail=['-movflags','+faststart'] if target in ('mp4','mov') else []
            run(base+common+['-c','copy']+tail+[out]);probe(out);return
        except RuntimeError: pass
    # Tone-map HDR only when re-encoding, retaining HDR streams untouched on remux.
    filters=[]
    if video.get('color_transfer') in ('smpte2084','arib-std-b67'):
        filters.append('zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv')
    filters.append('scale=trunc(iw/2)*2:trunc(ih/2)*2')
    encoding=['-c:v','libvpx-vp9','-crf','20' if quality=='best' else '34','-b:v','0','-row-mt','1','-c:a','libopus'] if target=='webm' else ['-c:v','libx264','-crf','18' if quality=='best' else '25','-preset','medium','-c:a','aac','-b:a','256k' if quality=='best' else '128k']
    tail=['-movflags','+faststart'] if target in ('mp4','mov') else []
    run(base+common+['-vf',','.join(filters),'-pix_fmt','yuv420p']+encoding+tail+[out]);probe(out)

def safe_name(name):
    p=PurePosixPath(name)
    if not name or p.is_absolute() or '..' in p.parts or '\\' in name: raise ValueError('Archive contains an unsafe path: '+name)
    return str(p)

def archive(p,target,out):
    # Stream entry contents directly between containers; never extract paths to disk.
    zin=zipfile.ZipFile(p) if ext(p)=='zip' else None
    tin=tarfile.open(p,'r:*') if zin is None else None
    try:
        entries=zin.infolist() if zin else tin.getmembers()
        total=sum(e.file_size if zin else e.size for e in entries)
        if total > shutil.disk_usage(out.parent).free * .9: raise ValueError('Not enough free disk space for the expanded archive contents.')
        if target=='zip': dest=zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED,allowZip64=True)
        else: dest=tarfile.open(out,{'tar':'w','tar.gz':'w:gz','tar.xz':'w:xz'}[target])
        paths = {}
        with dest:
            for e in entries:
                name=safe_name(e.filename if zin else e.name)
                isdir=e.is_dir() if zin else e.isdir()
                if (zin and (e.external_attr>>16)&0o170000==0o120000) or (tin and not (e.isfile() or e.isdir())): raise ValueError('Archive contains a link or special file; conversion stopped to preserve its meaning.')
                if name == '.' and isdir:
                    continue
                # A tar can repeat a name to update a file, and the last copy
                # wins. Two different names must not become the same file.
                original = e.filename if zin else e.name
                if paths.setdefault(name, original) != original:
                    raise ValueError('Archive contains a duplicate path: ' + name)
                mode = (e.external_attr >> 16) if zin else e.mode
                file_mode = 0o644 | (mode & 0o111)
                src=zin.open(e) if zin and not isdir else tin.extractfile(e) if tin and not isdir else None
                try:
                    if target=='zip':
                        if isdir: dest.writestr(name.rstrip('/')+'/',b'')
                        else:
                            info = zipfile.ZipInfo(name)
                            info.create_system = 3  # Unix file mode in external_attr
                            info.external_attr = (0o100000 | file_mode) << 16
                            info.compress_type = zipfile.ZIP_DEFLATED
                            with dest.open(info, 'w', force_zip64=True) as stream:
                                shutil.copyfileobj(src, stream, 1024*1024)
                    else:
                        item=tarfile.TarInfo(name);item.type=tarfile.DIRTYPE if isdir else tarfile.REGTYPE;item.size=0 if isdir else (e.file_size if zin else e.size);item.mode=0o755 if isdir else file_mode
                        dest.addfile(item,src)
                finally:
                    if src:src.close()
    finally:
        if zin:zin.close()
        if tin:tin.close()

def pack(p,out):
    with zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED,allowZip64=True) as z:
        if not p.is_dir(): z.write(p,p.name);return
        z.write(p,p.name)
        for root,dirs,files in os.walk(p,followlinks=False):
            for name in dirs+files:
                f=Path(root)/name
                if f.is_symlink(): raise ValueError('This folder contains symbolic links. Packaging stopped to avoid changing their meaning.')
                z.write(f,str(f.relative_to(p.parent)))

def read_data(p):
    e=ext(p)
    if e=='plist': return plistlib.loads(p.read_bytes())
    if e in ('jsonl','ndjson'): return [json.loads(line) for line in p.read_text(encoding='utf-8-sig').splitlines() if line.strip()]
    return json.loads(p.read_text(encoding='utf-8-sig'))

def write_data(data,target,out):
    if target=='json':out.write_text(json.dumps(data,ensure_ascii=False,indent=2,allow_nan=False)+'\n')
    elif target=='plist':out.write_bytes(plistlib.dumps(data))
    elif target=='jsonl':
        if not isinstance(data,list):raise ValueError('JSON Lines requires a top-level list.')
        out.write_text(''.join(json.dumps(x,ensure_ascii=False,allow_nan=False)+'\n' for x in data))
    elif target=='csv':
        if not isinstance(data,list) or not data or not all(isinstance(x,dict) for x in data):raise ValueError('CSV requires a nonempty list of objects.')
        keys=list(dict.fromkeys(k for x in data for k in x))
        if any(set(row)!=set(keys) for row in data):raise ValueError('All objects must have the same fields for a faithful CSV conversion.')
        if any(isinstance(v,(dict,list)) or v is None for row in data for v in row.values()):raise ValueError('Nested values or nulls cannot be represented faithfully in CSV.')
        with out.open('w',newline='',encoding='utf-8') as f:
            writer=csv.DictWriter(f,fieldnames=keys);writer.writeheader();writer.writerows(data)

def publish(files,p,directory,target):
    base=p.name[:-len(ext(p))-1] if ext(p) else p.name
    rename_exclusive = ctypes.CDLL(None, use_errno=True).renamex_np
    rename_exclusive.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint]
    with tempfile.TemporaryDirectory(prefix='.file-converter-result-', dir=directory) as temporary:
        if len(files) == 1 and files[0].is_file():
            assembled = files[0]
            suffix = '.' + target if target in ('tar.gz','tar.xz') else assembled.suffix
        else:
            assembled = Path(temporary) / 'result'
            assembled.mkdir()
            for src in files:
                src.rename(assembled / src.name)
            suffix = ''
        index = 0
        while True:
            tag = '' if index == 0 else ' %d' % (index + 1)
            dest = directory / (base + ' (converted' + tag + ')' + suffix)
            if rename_exclusive(os.fsencode(assembled), os.fsencode(dest), 4) == 0:
                return dest
            if ctypes.get_errno() != errno.EEXIST:
                code = ctypes.get_errno()
                raise OSError(code, os.strerror(code), dest)
            index += 1

def convert(p,id,quality,directory):
    allowed={x['id'] for x in inspect(p)['formats']}
    if id not in allowed:raise ValueError('This output format is not available for this file.')
    if p.is_symlink():raise ValueError('Please drop the original file, not a symbolic link.')
    before=(p.stat().st_size,p.stat().st_mtime_ns)
    directory=directory or p.parent
    if p.is_dir() and (directory.resolve()==p.resolve() or p.resolve() in directory.resolve().parents):
        raise ValueError('Choose an output folder outside the folder being packaged.')
    kind,target=id.split('_',1)
    with tempfile.TemporaryDirectory(prefix='.file-converter-',dir=directory) as tmp:
        stage=Path(tmp);out=stage/('result.'+target)
        if kind=='image':
            args=[MAGICK,'-limit','memory','512MiB','-limit','map','1GiB',str(p)+'[0]','-auto-orient']
            if target in ('jpg','bmp','pdf'):args+=['-background','white','-alpha','remove','-alpha','off']
            if target=='ico':args+=['-resize','256x256','-define','icon:auto-resize=256,128,64,48,32,16']
            args+=['-quality','95' if quality=='best' else '80',out]
            run(args)
        elif kind in ('video','audio'):media(p,target,kind,quality,out)
        elif kind=='subtitle':run([FFMPEG,'-nostdin','-v','error','-i',p,out])
        elif kind=='office':
            if target in ('png','jpg'):
                intermediate=stage/'document';intermediate.mkdir();office(p,'pdf',intermediate)
                pdf=next(intermediate.glob('*.pdf'))
                run([PDFTOPPM,'-r','180' if quality=='best' else '120','-png' if target=='png' else '-jpeg',pdf,stage/'page'])
                shutil.rmtree(intermediate)
            else:office(p,target,stage)
        elif kind=='pandoc' or kind=='markup':
            if kind=='markup':
                doc=stage/'intermediate.docx';run([PANDOC,p,'-o',doc]);office(doc,'pdf',stage);doc.unlink()
            else:
                fmt={'md':'gfm','txt':'plain'}.get(target,target)
                args=[PANDOC,p,'-t',fmt,'--standalone','--resource-path',p.parent,'-o',out]
                if target=='md':args+=['--extract-media=assets']
                if target=='html':args+=['--embed-resources']
                run(args,cwd=stage)
        elif kind=='pdf':
            if target=='txt':
                run([PDFTOTEXT,'-layout',p,out])
                if not out.read_text().strip():raise ValueError('No embedded text was found. This PDF may need OCR.')
            else:run([PDFTOPPM,'-r','180' if quality=='best' else '120','-png' if target=='png' else '-jpeg',p,stage/'page'])
        elif kind=='ebook':run([CALIBRE,p,out])
        elif kind=='archive':archive(p,target,out)
        elif kind=='pack':pack(p,out)
        elif kind=='data':write_data(read_data(p),target,out)
        elif kind=='table':
            with p.open(newline='',encoding='utf-8-sig') as f:
                reader=csv.DictReader(f,delimiter='\t' if ext(p)=='tsv' else ',');names=reader.fieldnames
                if not names or len(set(names))!=len(names) or any(not n for n in names):raise ValueError('Table requires unique, nonempty column names.')
                rows=list(reader)
                if any(None in r or any(v is None for v in r.values()) for r in rows):raise ValueError('Rows have inconsistent numbers of columns.')
            write_data(rows,'json',out)
        files=sorted(stage.iterdir())
        if not files or any(f.is_file() and f.stat().st_size==0 for f in files):raise RuntimeError('No valid output was produced. The source may be damaged, encrypted, or unsupported by the conversion tool.')
        if not p.is_dir() and before!=(p.stat().st_size,p.stat().st_mtime_ns):raise RuntimeError('The source changed while converting. Try again after saving or copying it finishes.')
        output=publish(files,p,directory,target)
    return {'output':str(output)}

def legacy_airdrop_status():
    label = f'gui/{os.getuid()}/local.airdrop-media-converter'
    return subprocess.run(['/bin/launchctl', 'print', label], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode == 0

def air_signature(path):
    stat = path.stat()
    return [stat.st_ino, stat.st_size, stat.st_mtime_ns]

def watch_airdrop(folder, since):
    # The legacy job allocates a new filename on every collision, including
    # between invocations. It keeps ownership of Downloads until it is retired.
    if legacy_airdrop_status():
        return waiting_for_legacy()
    # Release and developer builds share the same watch folder.
    lock = os.open(folder, os.O_RDONLY | os.O_DIRECTORY)
    try:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return {'status': 'Another Bento instance is scanning Downloads.'}
        return airdrop_scan(folder, since)
    finally:
        os.close(lock)

def waiting_for_legacy():
    return {'status': 'Waiting for AirDrop Converter to be retired.', 'retry': True}

def airdrop_scan(folder, since, *, now=None):
    legacy_path = HOME / 'Library/Application Support/AirDrop Converter/state.json'
    try:
        legacy = json.loads(legacy_path.read_text())['files']
    except FileNotFoundError:
        legacy = {}
    # Read metadata in process rather than launching xattr per file on every poll.
    getxattr = ctypes.CDLL(None, use_errno=True).getxattr
    getxattr.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_void_p,
                         ctypes.c_size_t, ctypes.c_uint32, ctypes.c_int]
    getxattr.restype = ctypes.c_ssize_t
    buffer = ctypes.create_string_buffer(4096)

    def attribute(path, name):
        count = getxattr(os.fsencode(path), name.encode(), buffer, len(buffer), 0, 1)  # XATTR_NOFOLLOW
        if count >= 0:
            return buffer.raw[:count].strip()
        if ctypes.get_errno() == errno.ERANGE:
            return subprocess.run(['/usr/bin/xattr', '-s', '-p', name, path], capture_output=True).stdout.strip()
        return b''

    receipt = 'com.sachinmitra.bento.airdrop-source'
    now = time.time() if now is None else now
    copied = 0
    errors = []
    items = list(folder.iterdir())
    for source in items:
        extension = ext(source)
        if source.name.startswith('.') or extension not in AIRDROP_PHOTOS | AIRDROP_VIDEOS:
            continue
        try:
            if source.is_symlink() or not source.is_file():
                continue
            stat = source.stat()
            if not stat.st_size or stat.st_birthtime < since or now - max(stat.st_birthtime, stat.st_mtime) < 15:
                continue
            signature = air_signature(source)
            if legacy.get(source.name, {}).get('done') and legacy[source.name].get('sig') == signature:
                continue
            quarantine = attribute(source, 'com.apple.quarantine').split(b';')
            if len(quarantine) < 3 or quarantine[2] != b'sharingd':
                continue
            target = 'jpg' if extension in AIRDROP_PHOTOS else 'mp4'
            key = hashlib.sha256(os.fsencode(source.name) + repr(signature).encode()).hexdigest()
            candidates = [source.with_suffix('.' + target)]
            candidates += [item for item in items
                           if item.suffix == '.' + target and item.stem.startswith(source.stem + ' (converted')]
            for candidate in candidates:
                if attribute(candidate, receipt) == key.encode():
                    break
            else:
                with tempfile.TemporaryDirectory(prefix='.bento-airdrop-', dir=folder) as temporary:
                    output = Path(temporary) / ('result.' + target)
                    if target == 'jpg':
                        run(['/usr/bin/sips', '-s', 'format', 'jpeg', '-s', 'formatOptions', '90',
                             source, '--out', output])
                        with output.open('rb') as stream:
                            if stream.read(2) != b'\\xff\\xd8':
                                raise RuntimeError('The image converter did not produce JPEG.')
                    elif FFMPEG and FFPROBE:
                        media(source, target, 'video', 'best', output)
                    else:
                        raise RuntimeError('FFmpeg is required to convert AirDrop video.')
                    if air_signature(source) != signature or not output.stat().st_size:
                        raise RuntimeError('The source changed while converting.')
                    if legacy_airdrop_status():
                        return waiting_for_legacy()
                    run(['/usr/bin/xattr', '-w', receipt, key, output])
                    index = 0
                    while True:
                        tag = '' if index == 0 else ' (converted)' if index == 1 else f' (converted {index})'
                        destination = folder / (source.stem + tag + '.' + target)
                        try:
                            os.link(output, destination)
                            copied += 1
                            break
                        except FileExistsError:
                            if attribute(destination, receipt) == key.encode():
                                break
                            index += 1
        except FileNotFoundError:
            continue
        except Exception as error:
            errors.append(f'{source.name}: {error}')
    if errors:
        return {'status': errors[0], 'retry': True}
    if copied == 1:
        return {'status': 'Converted one AirDrop item.'}
    return {'status': f'Converted {copied} AirDrop items.' if copied else 'Watching Downloads for AirDrop media.'}

def main():
    parser=argparse.ArgumentParser();parser.add_argument('operation',choices=['inspect','convert','airdrop','optimize-video']);parser.add_argument('path');parser.add_argument('--target');parser.add_argument('--quality',default='best');parser.add_argument('--destination');parser.add_argument('--since',type=float,default=0)
    args=parser.parse_args();p=Path(args.path).absolute()
    try:
        if args.operation == 'airdrop':
            result = watch_airdrop(p, args.since)
        elif args.operation == 'optimize-video':
            if not FFMPEG or not FFPROBE:
                raise RuntimeError('FFmpeg is required for video optimization.')
            if p.is_symlink() or not p.is_file() or category(p) != 'Video':
                raise ValueError('Choose an original video file.')
            before = air_signature(p)
            output = Path(args.destination)
            media(p, 'mp4', 'video', 'smaller', output)
            if air_signature(p) != before:
                raise RuntimeError('The source changed while optimizing.')
            result = {'output': str(output)}
        elif args.operation == 'inspect':
            result = inspect(p)
        else:
            result = convert(p, args.target, args.quality, Path(args.destination) if args.destination else None)
        print(json.dumps(result))
    except KeyboardInterrupt:
        print(json.dumps({'error':'Conversion cancelled.'}));sys.exit(2)
    except Exception as error:
        print(json.dumps({'error':str(error)}));sys.exit(1)
if __name__=='__main__':main()
