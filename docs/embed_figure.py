import base64, re, pathlib

page = pathlib.Path("dashboard/pages/compressor.md")
b64 = lambda f: "data:image/png;base64," + base64.b64encode(
    pathlib.Path("dashboard/static", f).read_bytes()).decode()

text = page.read_text()
text = re.sub(r'const lightImg = ".*?";', lambda m: f'const lightImg = "{b64("double_whammy.png")}";', text)
text = re.sub(r'const darkImg = ".*?";', lambda m: f'const darkImg = "{b64("double_whammy_dark.png")}";', text)
page.write_text(text)
print("embedded")
