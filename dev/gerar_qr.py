# Gera os arquivos do QR Code em qr/ (precisa de opencv-python, numpy e pillow).
# Uso: python3 dev/gerar_qr.py [slug]   ->  qr/<slug>-qr.png, qr/<slug>-qr.svg, qr/<slug>-qr-logo.png
import sys, pathlib, cv2, numpy as np
from PIL import Image
raiz = pathlib.Path(__file__).resolve().parent.parent
slug = (sys.argv[1] if len(sys.argv) > 1 else "cofre60").lower()
URL = f"https://edigkrrvaukjuvxfmiml.supabase.co/functions/v1/qr/{slug}"
p = cv2.QRCodeEncoder_Params(); p.correction_level = cv2.QRCodeEncoder_CORRECT_LEVEL_H
mods = (cv2.QRCodeEncoder.create(p).encode(URL) < 128).astype(np.uint8)
ys, xs = np.where(mods == 1); core = mods[ys.min():ys.max()+1, xs.min():xs.max()+1]
k = core.shape[0]; q = 4; N = k + 2*q
full = np.zeros((N, N), np.uint8); full[q:q+k, q:q+k] = core
d = []
for y in range(N):
    x = 0
    while x < N:
        if full[y, x]:
            s = x
            while x < N and full[y, x]: x += 1
            d.append(f"M{s} {y}h{x-s}v1h-{x-s}z")
        else: x += 1
out = raiz / "qr"; out.mkdir(exist_ok=True)
(out/f"{slug}-qr.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {N} {N}" shape-rendering="crispEdges"><rect width="{N}" height="{N}" fill="#fff"/><path fill="#000" d="{"".join(d)}"/></svg>')
img = np.kron(1 - full, np.ones((2000//N, 2000//N), np.uint8)) * 255
Image.fromarray(img).convert("L").save(out/f"{slug}-qr.png")
base = Image.fromarray(img).convert("RGB"); W = base.size[0]
logo = Image.open(raiz/"dev"/"logo.png").convert("RGBA"); ls = int(W*0.22); logo = logo.resize((ls, int(ls*logo.size[1]/logo.size[0])), Image.LANCZOS)
pad = int(ls*0.12); box = Image.new("RGB", (logo.size[0]+2*pad, logo.size[1]+2*pad), "white")
base.paste(box, ((W-box.size[0])//2, (W-box.size[1])//2)); base.paste(logo, ((W-logo.size[0])//2, (W-logo.size[1])//2), logo)
base.save(out/f"{slug}-qr-logo.png")
det = cv2.QRCodeDetector()
for f in (f"{slug}-qr.png", f"{slug}-qr-logo.png"):
    v, _, _ = det.detectAndDecode(cv2.imread(str(out/f)))
    print(f, "OK" if v == URL else "FALHOU: confira antes de imprimir")
