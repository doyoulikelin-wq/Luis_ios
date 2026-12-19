"""Rebuild the bundled WidgetKit clock stencil with fontTools. Not needed to build the app."""
from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

# Each clock reading exposes one cell in a 10 by 5 grid. Keep the preceding
# cell open under it until the new clock text has been drawn on all layers.
glyphs = {}
metrics = {}


def add(name, frame=None, stride=1):
    pen = TTGlyphPen(None)
    left = 0
    if frame is not None:
        for i in (frame - stride, frame):
            if i < 0:
                continue
            x, y = i % 10 * 100, 800 - i // 10 * 200
            left = x if i == frame - stride or frame < stride else min(x, left)
            pen.moveTo((x, y))
            pen.lineTo((x, y + 200))
            pen.lineTo((x + 100, y + 200))
            pen.lineTo((x + 100, y))
            pen.closePath()
    glyphs[name] = pen.glyph()
    metrics[name] = (1000, left)


for name in ('.notdef', 'space', 'dot', 'colon'):
    add(name)
for i in range(10):
    add(f'd{i}', 5 * i, 5)  # iOS 17 whole seconds
for i in range(50):
    add(f's{i}', i)

fb = FontBuilder(1000, isTTF=True)
fb.setupGlyphOrder(list(glyphs))
fb.setupCharacterMap({**{48 + i: f'd{i}' for i in range(10)}, 32: 'space', 46: 'dot', 58: 'colon'})
fb.setupGlyf(glyphs)
fb.setupHorizontalMetrics(metrics)
fb.setupHorizontalHeader(ascent=1000, descent=0, lineGap=0)
fb.setupNameTable(dict(familyName='RippleDial', styleName='Regular', uniqueFontIdentifier='RippleDial-Regular',
                       fullName='RippleDial Regular', psName='RippleDial-Regular', version='Version 1.000'))
fb.setupOS2(sTypoAscender=1000, sTypoDescender=0, sTypoLineGap=0, usWinAscent=1000, usWinDescent=0,
            sCapHeight=1000, sxHeight=1000)
fb.setupPost()
fb.setupMaxp()
# Last whole second + decimal point + tenth of a second.
rules = '\n'.join(f'sub d{i} dot d{j} by s{(10*i+j) % 50};' for i in range(10) for j in range(10))
addOpenTypeFeaturesFromString(fb.font, 'languagesystem DFLT dflt; languagesystem latn dflt; feature rlig {\n'
                              + rules + '\n} rlig;')
fb.font.recalcTimestamp = False
fb.font['head'].created = fb.font['head'].modified = 3880000000
fb.save(Path(__file__).resolve().parents[1] / 'Island' / 'RippleDial.ttf')
