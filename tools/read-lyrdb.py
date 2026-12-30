import xml.etree.ElementTree as ET
import sys

p = sys.argv[1]
r = ET.parse(p).getroot()
cats = r.findall("./categories/category")
print("=== rules the deck REPORTED ===")
for c in cats:
    name = c.findtext("name")
    d = (c.findtext("description") or "").strip()
    items = c.findall("./items/item")
    print("  %-12s items=%-4d %s" % (name, len(items), d[:110]))
top = r.findall("./items/item")
print("TOTAL top-level items:", len(top))
for i in top:
    print("  cell=%s value=%s" % (i.get("cell"), i.get("value")))
