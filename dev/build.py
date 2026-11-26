# Gera index.html e admin.html com o logo embutido: python3 dev/build.py
import base64, pathlib
d = pathlib.Path(__file__).parent
logo = "data:image/png;base64," + base64.b64encode((d/"logo.png").read_bytes()).decode()
qr_svg = (d.parent/"qr"/"cofre60-qr.svg").read_text()
for src, out in (("template.html", "index.html"), ("admin_template.html", "admin.html")):
    (d.parent/out).write_text((d/src).read_text().replace("__LOGO__", logo).replace("__QR_SVG__", qr_svg))
print("ok")
