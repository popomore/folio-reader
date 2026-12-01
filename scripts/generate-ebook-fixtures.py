#!/usr/bin/env python3
"""Generate independent EPUB fixtures without downloading books."""
from pathlib import Path
import sys
import zipfile

root = Path(sys.argv[1])
root.mkdir(parents=True, exist_ok=True)
container = '''<?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/package.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'''
chapter = '''<?xml version="1.0" encoding="UTF-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>First</title><style>body {display:none}</style><script>window.epubExecuted=true</script></head><body><h1 id="start">First chapter</h1><p>EPUB reading fixture with a local illustration.</p><img id="local-image" src="../Images/pixel.png" alt="Green illustration"/><img id="remote-image" src="https://example.invalid/blocked.png"/><p><a id="next-chapter" href="chapter2.xhtml#中文%25">Continue reading</a></p><p onclick="window.epubExecuted=true">Scripts must not run.</p><iframe src="https://example.invalid/blocked"></iframe>''' + ''.join(f'<p>Reading paragraph {i} for scrolling and chapter position.</p>' for i in range(35)) + '</body></html>'
second = '''<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Second</title></head><body><h1 id="中文%">第二章</h1><p>中文电子书内容。</p><a href="chapter10.xhtml#start">Back to the first chapter</a></body></html>'''
nav = '''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>Contents</title></head><body><nav epub:type="landmarks"><ol><li><a href="Text/chapter2.xhtml">Wrong navigation</a></li></ol></nav><nav epub:type="toc"><ol><li><a href="Text/chapter10.xhtml#start">First <span>chapter</span></a><ol><li><a href="Text/chapter2.xhtml#中文%25">中文目录</a></li></ol></li><li><a href="Text/appendix.xhtml">Appendix</a></li><li><a href="https://example.invalid/remote">Remote</a></li></ol></nav></body></html>'''
ncx = '''<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap><navPoint id="one"><navLabel><text>First chapter</text></navLabel><content src="Text/chapter10.xhtml#start"/><navPoint id="two"><navLabel><text>中文目录</text></navLabel><content src="Text/chapter2.xhtml#中文%25"/></navPoint></navPoint></navMap></ncx>'''
# A larger, opaque illustration is useful for native screenshot inspection.
import struct
import zlib

def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 220, 120, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress((b'\0' + bytes([58, 142, 96]) * 220) * 120)) + chunk(b'IEND', b'')

def package(version='3.0', extra='', spine=None):
    return f'''<package xmlns="http://www.idpf.org/2007/opf" version="{version}" unique-identifier="id"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:identifier id="id">folio-fixture</dc:identifier><dc:title>Folio 电子书</dc:title><dc:creator>Folio QA</dc:creator></metadata><manifest><item id="two" href="Text/chapter2.xhtml" media-type="application/xhtml+xml"/><item id="one" href="Text/chapter10.xhtml" media-type="application/xhtml+xml"/><item id="appendix" href="Text/appendix.xhtml" media-type="application/xhtml+xml"/><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/><item id="picture" href="Images/pixel.png" media-type="image/png"/>{extra}</manifest><spine toc="ncx">{spine or '<itemref idref="one"/><itemref idref="two"/><itemref idref="appendix" linear="no"/>'}</spine></package>'''

def book(name, changes=None, remove=()):
    files = {'mimetype': b'application/epub+zip', 'META-INF/container.xml': container, 'OEBPS/package.opf': package(), 'OEBPS/nav.xhtml': nav, 'OEBPS/toc.ncx': ncx, 'OEBPS/Text/chapter10.xhtml': chapter, 'OEBPS/Text/chapter2.xhtml': second, 'OEBPS/Text/appendix.xhtml': second, 'OEBPS/Images/pixel.png': png}
    files.update(changes or {})
    with zipfile.ZipFile(root / name, 'w') as archive:
        for path, content in files.items():
            if path not in remove:
                archive.writestr(path, content, compress_type=zipfile.ZIP_STORED if path == 'mimetype' else zipfile.ZIP_DEFLATED)

book('epub3.epub')
book('svg-cover.epub', {'OEBPS/Text/chapter10.xhtml': chapter.replace('<p>EPUB reading fixture with a local illustration.</p>', '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" viewBox="0 0 220 120"><image width="220" height="120" xlink:href="../Images/pixel.png"/></svg><p>EPUB reading fixture with a local illustration.</p>')})
book('epub2.epub', {'OEBPS/package.opf': package('2.0')}, remove=('OEBPS/nav.xhtml',))
book('no-toc.epub', remove=('OEBPS/nav.xhtml', 'OEBPS/toc.ncx'))
book('utf16.epub', {'OEBPS/Text/chapter2.xhtml': second.encode('utf-16')})
book('fallback.epub', {'OEBPS/package.opf': package(extra='<item id="foreign" href="video.mp4" media-type="video/mp4" fallback="one"/>', spine='<itemref idref="foreign"/><itemref idref="two"/>')})
book('cycle.epub', {'OEBPS/package.opf': package(extra='<item id="foreign" href="video.mp4" media-type="video/mp4" fallback="foreign"/>', spine='<itemref idref="foreign"/>')})
book('repeated-spine.epub', {'OEBPS/package.opf': package(spine='<itemref idref="one"/><itemref idref="one"/>')})
book('large-chapter.epub', {'OEBPS/Text/chapter10.xhtml': '<html><body>' + 'x' * (8 * 1024 * 1024) + '</body></html>'})
book('missing-chapter.epub', remove=('OEBPS/Text/chapter2.xhtml',))
book('bad-mime.epub', {'mimetype': 'application/zip'})
book('bad-package.epub', {'OEBPS/package.opf': '<package><unclosed>'})
book('missing-spine.epub', {'OEBPS/package.opf': package(spine='<itemref idref="absent"/>')})
book('remote-spine.epub', {'OEBPS/package.opf': package(extra='<item id="remote" href="https://example.invalid/chapter.xhtml" media-type="application/xhtml+xml"/>', spine='<itemref idref="remote"/>')})
book('container-escape.epub', {'META-INF/container.xml': container.replace('OEBPS/package.opf', '../../outside.opf')})
book('unsafe-path.epub', {'../outside.txt': 'Outside'})
book('entities.epub', {'OEBPS/package.opf': '<!DOCTYPE package [<!ENTITY x "entity">]>' + package().replace('Folio 电子书', '&x;')})
book('external-entity.epub', {'OEBPS/package.opf': '<!DOCTYPE package [<!ENTITY x SYSTEM "file:///etc/passwd">]>' + package().replace('Folio 电子书', '&x;')})
book('deep-xml.epub', {'OEBPS/package.opf': '<package>' + '<x>' * 70 + '</x>' * 70 + '</package>'})
book('large-xml.epub', {'OEBPS/package.opf': '<package>' + 'x' * (4 * 1024 * 1024) + '</package>'})
encryption = '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#"><EncryptionMethod Algorithm="{}"/><CipherData><CipherReference URI="OEBPS/font.otf"/></CipherData></EncryptedData></encryption>'
book('drm.epub', {'META-INF/encryption.xml': encryption.format('http://www.w3.org/2001/04/xmlenc#aes128-cbc')})
book('obfuscated-font.epub', {'META-INF/encryption.xml': encryption.format('http://www.idpf.org/2008/embedding')})
(root / 'damaged.epub').write_bytes(b'Not a ZIP file')
print(f'Generated EPUB fixtures in {root}')
