from PIL import Image
from pathlib import Path

source = Path("ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png")
output = Path("ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png")

img = Image.open(source).convert("RGBA")

background = Image.new("RGB", img.size, (255, 255, 255))
background.paste(img, (0, 0), img)

background.save(output, format="PNG")
print("Fixed icon saved:", output)