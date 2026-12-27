import json, re, sys, pathlib

src = pathlib.Path(r"C:\Users\skate\AppData\Local\Temp\opencode\ssd-flash-id\src\nand_db.rs").read_text(encoding="utf-8")

def parse_simple_pairs(name):
    m = re.search(rf"const {name}: &\[\(u8, &str\)\] = &\[(.*?)\];", src, re.S)
    if not m:
        raise SystemExit("no table " + name)
    items = re.findall(r"\((0x[0-9A-Fa-f]+|\d+),\s*\"([^\"]*)\"\)", m.group(1))
    return {str(int(k, 0)): v for k, v in items}

def parse_pattern_table(name):
    m = re.search(rf"const {name}: &\[\(&str, u8, u8, &\[u8\]\)\] = &\[(.*?)\];", src, re.S)
    if not m:
        raise SystemExit("no pattern table " + name)
    rows = re.findall(r"\(\"([^\"]*)\",\s*(\d+),\s*(\d+),\s*&\[([^\]]*)\]\)", m.group(1))
    out = []
    for desc, off, ln, pat in rows:
        bs = bytes(int(x, 16) for x in re.findall(r"0x[0-9A-Fa-f]+", pat))
        assert len(bs) == int(ln), (desc, bs, ln)
        out.append({"desc": desc, "offset": int(off), "bytes": bs.hex()})
    return out

db = {
    "version": "1.0",
    "source": "NAND decode tables ported from ssd-flash-id (MIT, https://github.com/pseudolabel/ssd-flash-id), based on VLO research",
    "manufacturers": parse_simple_pairs("MANUFACTURERS"),
    "pattern_groups": [
        {"name": "micron_intel_spectek", "manufacturer_ids": [0x2C, 0x89, 0xB5], "patterns": parse_pattern_table("MICRON_INTEL_SPECTEK_TABLE")},
        {"name": "ymtc", "manufacturer_ids": [0x9B], "patterns": parse_pattern_table("YMTC_TABLE")},
    ],
    "toshiba_sandisk_tech": parse_simple_pairs("TOSHIBA_SANDISK_TECH"),
    "hynix_tech": parse_simple_pairs("HYNIX_TECH"),
    "samsung_tech_rtl": parse_simple_pairs("SAMSUNG_TECH_RTL"),
    "samsung_tech_smi_extra": parse_simple_pairs("SAMSUNG_TECH_SMI_EXTRA"),
}
out = pathlib.Path(r"B:\Projects\SSD_cheker\data\nand_db.json")
out.write_text(json.dumps(db, indent=1, ensure_ascii=False), encoding="utf-8")
print("written", out, "groups", [(g["name"], len(g["patterns"])) for g in db["pattern_groups"]], "mfr", len(db["manufacturers"]), "hynix", len(db["hynix_tech"]))
