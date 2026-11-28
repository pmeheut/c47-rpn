"""C47 RPN icon proposals, in the family style (Site/design/icons/make_icons.py):
a word on the calculator's own display above a wide ENTER key and a shift key.

C47's own marks: the graphite body of the app, the dot-matrix screen with its
softkey bar, and the single f/g shift key that is gold (f) then blue (g).
Nothing from SwissMicros' or the C47 team's artwork.
"""
import os, sys

S = 1024
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = sys.argv[1] if len(sys.argv) > 1 else HERE

DOTS = {
 'R': ["11110","10001","10001","11110","10100","10010","10001"],
 'P': ["11110","10001","10001","11110","10000","10000","10000"],
 'N': ["10001","11001","10101","10011","10001","10001","10001"],
 'C': ["01110","10001","10000","10000","10000","10001","01110"],
 '4': ["00010","00110","01010","10010","11111","00010","00010"],
 '7': ["11111","00001","00010","00100","01000","01000","01000"],
}

def dots(word, x0, y0, p, on, off):
    out = []
    for i, ch in enumerate(word):
        for r, row in enumerate(DOTS[ch]):
            for c, bit in enumerate(row):
                x = x0 + (i * 6.5 + c) * p; y = y0 + r * p
                out.append(f'<rect x="{x+3:.1f}" y="{y+3:.1f}" width="{p-6}" height="{p-6}" rx="4" '
                           f'fill="{on if bit == "1" else off}"/>')
    return '\n'.join(out)

FONT = 'font-family="Helvetica Neue, Arial, sans-serif"'

def text(x, y, size, label, fill, weight=700, anchor='middle', spacing=2):
    return (f'<text x="{x}" y="{y}" text-anchor="{anchor}" {FONT} font-weight="{weight}" '
            f'font-size="{size}" fill="{fill}" letter-spacing="{spacing}">{label}</text>')

def key(x, y, w, h, top, side, label=None, lc='#fff', size=64):
    t = text(x + w / 2, y + h / 2 + size * 0.36, size, label, lc) if label else ''
    return (f'<rect x="{x}" y="{y+14}" width="{w}" height="{h}" rx="34" fill="{side}"/>'
            f'<rect x="{x}" y="{y}" width="{w}" height="{h-6}" rx="34" fill="{top}"/>{t}')

def fg_key(x, y, w, h, label=True):
    """The f/g shift key: gold, its lower right blue (f once, g twice)."""
    clip = f'<clipPath id="fgk"><rect x="{x}" y="{y}" width="{w}" height="{h-6}" rx="34"/></clipPath>'
    b = f'<defs>{clip}</defs>'
    b += f'<rect x="{x}" y="{y+14}" width="{w}" height="{h}" rx="34" fill="#6f5320"/>'
    b += f'<g clip-path="url(#fgk)"><rect x="{x}" y="{y}" width="{w}" height="{h}" fill="#e3a43a"/>'
    b += f'<polygon points="{x+w},{y} {x+w},{y+h} {x},{y+h}" fill="#4f8fd6"/></g>'
    if label:
        b += text(x + w * 0.32, y + h * 0.42, 84, 'f', '#2a2216', 800, spacing=0)
        b += text(x + w * 0.70, y + h * 0.80, 84, 'g', '#0f2238', 800, spacing=0)
    return b

DEFS = '''<defs>
<linearGradient id="body" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#45474d"/><stop offset="1" stop-color="#1f2023"/></linearGradient>
<linearGradient id="lcd" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#dfe2d6"/><stop offset="1" stop-color="#c6cabb"/></linearGradient>
</defs>'''

def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{S}" height="{S}" viewBox="0 0 {S} {S}">{DEFS}{body}</svg>'

KEYS_Y = 640
INK, GHOST = '#26281f', 'rgba(38,40,31,0.04)'

def screen(h=430):
    return ('<rect width="1024" height="1024" fill="url(#body)"/>'
            f'<rect x="96" y="128" width="832" height="{h}" rx="36" fill="#121316"/>'
            f'<rect x="128" y="160" width="768" height="{h-64}" rx="22" fill="url(#lcd)"/>')

def softkeys(y):
    return ''.join(f'<rect x="{150 + i*122}" y="{y}" width="110" height="34" rx="4" fill="{INK}"/>' for i in range(6))

def a_dots_c47():
    """A: "C47" in dots with the softkey bar; dark ENTER, the gold/blue f/g key."""
    b = screen() + dots('C47', 162, 186, 40, INK, GHOST) + softkeys(476)
    b += key(96, KEYS_Y, 520, 250, '#4a4c52', '#141518', 'ENTER', '#f2f2f2', 76)
    b += fg_key(668, KEYS_Y, 260, 250)
    return svg(b)

def b_readable():
    """B: the app's readable screen: a status line, a stack of thin lines, a big
    1/7 cut short; dark ENTER, the f/g key in gold with "f/g"."""
    b = screen()
    b += ''.join(f'<rect x="{x}" y="186" width="{w}" height="14" rx="3" fill="{INK}" opacity="0.55"/>'
                 for x, w in [(170, 120), (420, 40), (560, 70), (700, 90)])
    b += ''.join(f'<rect x="{830 - 44}" y="{y}" width="44" height="44" rx="6" fill="{INK}" opacity="0.8"/>'
                 for y in (232, 300))
    b += text(866, 470, 170, '0.142 857', INK, 500, anchor='end', spacing=-4)
    b += key(96, KEYS_Y, 520, 250, '#4a4c52', '#141518', 'ENTER', '#f2f2f2', 76)
    b += key(668, KEYS_Y, 260, 250, '#e3a43a', '#6f5320', 'f/g', '#2a2216', 92)
    return svg(b)

def c_rpn_47():
    """C: "RPN" in dots, a gold and a blue label strip above the keys (C47's
    two shift colours), a dark ENTER and a "47" key."""
    b = screen(400) + dots('RPN', 162, 176, 38, INK, GHOST)
    b += '<rect x="96" y="574" width="400" height="24" rx="12" fill="#e3a43a"/>'
    b += '<rect x="528" y="574" width="400" height="24" rx="12" fill="#4f8fd6"/>'
    b += key(96, KEYS_Y, 520, 250, '#4a4c52', '#141518', 'ENTER', '#f2f2f2', 76)
    b += key(668, KEYS_Y, 260, 250, '#e3a43a', '#6f5320', '47', '#2a2216', 120)
    return svg(b)

# A is the one the app uses.
for name, f in [('a_dots_c47', a_dots_c47), ('b_readable', b_readable), ('c_rpn_47', c_rpn_47)]:
    if len(sys.argv) > 1:
        open(os.path.join(OUT, f'icon_c47_{name}.svg'), 'w').write(f())

# The platform icons, from A (as the family's: full bleed, macOS shape, Android foreground).
def body_less(s):
    """The art without its body rectangle (the first <rect> after the first </defs>)."""
    head, rest = s.split('</defs>', 1)
    i = rest.index('/>') + 2
    return head + '</defs>', rest[i:-len('</svg>')], rest[:i]

def variant(s, kind):
    head, art, body = body_less(s)
    if kind == 'mac':
        # macOS does not mask icons: a rounded square of 824 px with a margin.
        k = 824 / 1024
        clip = '<clipPath id="sq"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath>'
        return (head.replace('</defs>', clip + '</defs>') +
                f'<g clip-path="url(#sq)"><g transform="translate(100 100) scale({k})">{body}{art}</g></g></svg>')
    # Android adaptive foreground: art only, inside the 66 % safe zone.
    k = 0.66
    o = 512 * (1 - k)
    return head + f'<g transform="translate({o} {o}) scale({k})">{art}</g></svg>'

open(os.path.join(HERE, 'icon_c47.svg'), 'w').write(a_dots_c47())
for kind in ('mac', 'fg'):
    open(os.path.join(HERE, f'icon_c47_{kind}.svg'), 'w').write(variant(a_dots_c47(), kind))
print('ok')
