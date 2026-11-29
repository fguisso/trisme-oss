"""Generate native vector icon layers from the editable Hermes SVG (stdlib only)."""
from pathlib import Path
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
brand = root / 'assets/brand'
source = (brand / 'hermes-symbol.svg').read_text()
svg = ET.fromstring(source)
assert svg.attrib['viewBox'] == '0 0 128 128'
paths = [node.attrib['d'] for node in svg.findall('.//{http://www.w3.org/2000/svg}path')]
assert paths
# AAPT2 replaces oversized UTF-16 resource strings with STRING_TOO_LARGE.
assert all(len(d.encode('utf-16-le')) < 65534 for d in paths), 'Compact oversized SVG paths before generating Android resources'
scale = svg.attrib['data-icon-scale']
tx = svg.attrib['data-icon-x']
ty = svg.attrib['data-icon-y']
ink = '#DDBB79'
background = '#142B33'
(brand / 'hermes-symbol-white.svg').write_text(source.replace('fill="#000000"', 'fill="#FFFFFF"'))
glyph = f'<g fill="{ink}" fill-rule="evenodd" transform="translate({tx} {ty}) scale({scale})">' + ''.join(f'<path d="{d}"/>' for d in paths) + '</g>'
(brand / 'hermes-app-icon.svg').write_text('<svg xmlns="http://www.w3.org/2000/svg" width="512" height="512" viewBox="0 0 128 128"><title>Hermes - ícone do app</title>' + f'<path fill="{background}" d="M0 0H128V128H0Z"/>' + glyph + '</svg>\n')
res = root / 'android/app/src/main/res'

def vector(with_background=False, color=ink):
    output = '<!-- Generated from assets/brand/hermes-symbol.svg. -->\n'
    output += '<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="128" android:viewportHeight="128">\n'
    if with_background:
        output += f'    <path android:fillColor="{background}" android:pathData="M0,0H128V128H0Z" />\n'
    output += f'    <group android:scaleX="{scale}" android:scaleY="{scale}" android:translateX="{tx}" android:translateY="{ty}">\n'
    output += ''.join(f'        <path android:fillColor="{color}" android:fillType="evenOdd" android:pathData="{d}" />\n' for d in paths)
    return output + '    </group>\n</vector>\n'

(res / 'drawable/ic_hermes.xml').write_text(vector(True))
(res / 'drawable/ic_hermes_foreground.xml').write_text(vector())
(res / 'drawable/ic_hermes_monochrome.xml').write_text(vector(color='#000000'))
(res / 'drawable/ic_hermes_background.xml').write_text('<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">\n' + f'    <solid android:color="{background}" />\n</shape>\n')
(res / 'mipmap-anydpi').mkdir(exist_ok=True)
(res / 'mipmap-anydpi/ic_launcher.xml').write_text(vector(True))
for qualifier in ['mipmap-anydpi-v26', 'mipmap-anydpi-v33']:
    (res / qualifier).mkdir(exist_ok=True)
    monochrome = '    <monochrome android:drawable="@drawable/ic_hermes_monochrome" />\n' if qualifier.endswith('v33') else ''
    (res / qualifier / 'ic_launcher.xml').write_text('<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n    <background android:drawable="@drawable/ic_hermes_background" />\n    <foreground android:drawable="@drawable/ic_hermes_foreground" />\n' + monochrome + '</adaptive-icon>\n')
print(f'Generated Hermes vectors from {len(paths)} paths.')
