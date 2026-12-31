"""Builds docs/reader.html, the offline reader: one file with the page modules, style and fonts inside, so that it opens from a disk or a USB stick without a network.
python tools/build_reader.py          writes the file
python tools/build_reader.py --check  only says whether the file is up to date"""
import base64, hashlib, pathlib, re, sys
DOCS = pathlib.Path(__file__).resolve().parent.parent / 'docs'
SWAP = {'router.js': 'reader_router.js'}                       # the module that talks to the databases is replaced by the one that answers from the package
GIVEN = {'config.js': 'const DATABASES = [{ name: "DB01" }, { name: "DB02" }]; Object.assign(X, { DATABASES });', 'trash.js': 'Object.assign(X, { removeButton: () => null });'}
done, out, wants, gives = set(), [], [], {'config.js': ['DATABASES'], 'trash.js': ['removeButton']}

def names(text): return ', '.join(re.sub(r'^(\S+) as (\S+)$', r'\1: \2', x.strip()) for x in text.split(',') if x.strip())
def add(name):
    name = SWAP.get(name, name)
    if name in done: return
    done.add(name)
    if name in GIVEN: out.append(f'M["{name}"] = (() => {{ const X = {{}}; {GIVEN[name]} return X; }})();'); return
    s = (DOCS / name).read_text(encoding='utf-8'); late = []
    for what, x in re.findall(r'^import \{([^}]*)\} from "\./([\w.]+)";', s, re.M): add(x); wants.extend([(name, SWAP.get(x, x), y.split()[0]) for y in what.split(',') if y.strip()])
    s = re.sub(r'^import \{([^}]*)\} from "\./([\w.]+)";', lambda m: f'const {{ {names(m[1])} }} = M["{SWAP.get(m[2], m[2])}"];', s, flags=re.M)
    late = [SWAP.get(x, x) for x in re.findall(r'await import\("\./([\w.]+)"\)', s)]
    s = re.sub(r'await import\("\./([\w.]+)"\)', lambda m: f'M["{SWAP.get(m[1], m[1])}"]', s).replace('import.meta.url', '""')
    ex = []
    def keep(m): ex.append(m[3]); return f'{m[1] or ""}{m[2]} {m[3]}'
    def both(m): ex.extend(x.strip() for x in m[1].split(',')); return f'const [{m[1]}]'
    s = re.sub(r'^export const \[([^\]]+)\]', both, s, flags=re.M)
    s = re.sub(r'^export ((?:async )?)(function|class|const|let) ([\w$]+)', keep, s, flags=re.M)
    # `export const a = 1, b = 2;` on one line: the names after the first
    for line in (DOCS / name).read_text(encoding='utf-8').splitlines():
        if line.startswith('export const ') and re.match(r'export const [A-Z]+ = [^,;]+, [A-Z]+ = ', line): ex.extend(re.findall(r'(?:const|,) ([A-Z]+) = ', line))
    if re.search(r'^\s*(import|export)\b', s, re.M): sys.exit(f'{name}: an import or export of a form this script does not know')
    gives[name] = ex
    out.append(f'M["{name}"] = (() => {{\n{s}\nreturn {{ {", ".join(dict.fromkeys(ex))} }};\n}})();')
    for x in late: add(x)

add('export.js'); add('reader.js')
lost = [w for w in wants if w[2] not in gives[w[1]]]
if lost: sys.exit(f'names that are not there: {lost}')
def b64(p):
    t = base64.b64encode(p.read_bytes()).decode()
    return '\n'.join(t[i:i + 72] for i in range(0, len(t), 72))   # atob skips the line ends; in one piece, bytes of the font look like a cloud access key to secret scanners
fonts = 'M["export.js"].setFonts({ regular: B(`%s`), bold: B(`%s`) });' % (b64(DOCS / 'fonts/NotoSans-Regular.ttf'), b64(DOCS / 'fonts/NotoSans-Bold.ttf'))
start = out.pop()                                               # reader.js draws the first page as soon as it runs: last of all
script = '"use strict";\nconst M = {}, B = (t) => Uint8Array.from(atob(t), (c) => c.charCodeAt(0)).buffer;\n' + '\n'.join(out) + '\n' + fonts + '\n' + start + '\n'
script = script.replace('</script', '<\\/script')
style = (DOCS / 'style.css').read_text(encoding='utf-8')
sha = lambda t: "'sha256-" + base64.b64encode(hashlib.sha256(t.encode()).digest()).decode() + "'"
page = f'''<!doctype html>
<html lang="vi">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src {sha(script)}; style-src {sha(style)}; img-src data:; connect-src 'none'; form-action 'none'; base-uri 'none'">
<meta name="referrer" content="no-referrer">
<meta name="robots" content="noindex">
<title>QA-FORM – Trình đọc ngoại tuyến</title>
<style>{style}</style>
</head>
<body>
<p class="fake">NGOẠI TUYẾN – CHỈ ĐỌC. Nội dung là bản chụp lúc lập gói, có thể đã có Revision mới hơn trong hệ thống.</p>
<header id="top" hidden></header>
<div id="message" role="status" aria-live="polite"></div>
<main id="main"><p>Trình đọc cần Chrome hoặc Edge bản mới, có bật JavaScript.</p></main>
<script>{script}</script>
</body>
</html>
'''
target = DOCS / 'reader.html'; same = target.is_file() and target.read_bytes() == page.encode()
if '--check' in sys.argv: print('up to date' if same else 'NOT up to date: run tools/build_reader.py'); sys.exit(not same)
if not same: target.write_bytes(page.encode())
print(f'reader.html {len(page.encode()) / 1e6:.2f} MB, {len(done)} modules')
