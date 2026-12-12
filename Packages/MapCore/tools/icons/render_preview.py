"""Screenshots preview.html to preview.png (needs Playwright with Chromium: pip install playwright)."""
from pathlib import Path

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1160, "height": 600}, device_scale_factor=2)
    page.goto((HERE / "preview.html").as_uri())
    page.screenshot(path=str(HERE / "preview.png"), full_page=True)
    browser.close()
print("preview.png written")
