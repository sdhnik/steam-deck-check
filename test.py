"""Offline smoke tests for Deck Check. No access to an actual Steam library."""
import os, stat, subprocess, sys, tempfile, zipfile
from pathlib import Path
src = Path(__file__).resolve().with_name("Deck-Check.sh")
archive = src.with_suffix(".zip")
if "--pack" in sys.argv:
    with zipfile.ZipFile(archive, "w") as z:
        info = zipfile.ZipInfo(src.name)
        info.create_system = 3
        info.external_attr = 0o100755 << 16
        z.writestr(info, src.read_bytes())
with zipfile.ZipFile(archive) as z:
    assert z.namelist() == [src.name]
    assert z.testzip() is None
    assert z.read(src.name) == src.read_bytes()
    assert z.getinfo(src.name).external_attr >> 16 & stat.S_IXUSR
subprocess.run(["bash","-n",str(src)],check=True)
with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    steam = home / ".local/share/Steam/steamapps"
    def preview():
        return subprocess.check_output(["bash",str(src),"--preview-only"],
            env={"HOME":tmp,"PATH":"/usr/bin:/bin","LANG":"C.UTF-8"},text=True,timeout=30)
    assert "Не знайдено стандартної бібліотеки" in preview()
    for appid,name in [(1,"Game Test"),(2,"Proton 10.0")]:
        directory = steam/"common"/name
        directory.mkdir(parents=True)
        (directory/"private_file").write_bytes(b"x"*1048576)
        (steam/("appmanifest_%s.acf"%appid)).write_text('"name" "%s"\n"installdir" "%s"\n"LastOwner" "12345678901234567"'%(name,name))
    for directory in ["compatdata/1","shadercache/999",".hidden"]:
        path = steam / directory
        path.mkdir(parents=True)
        (path/"secret").write_bytes(b"xyz")
    (steam/"compatdata/1/link").symlink_to(home)
    before = set(home.rglob("*"))
    report = preview()
    assert before == set(home.rglob("*"))
    assert report.count("Game Test [1]") == 2
    assert "Proton 10.0 [2]" in report and "Маніфест не знайдено [999]" in report
    assert "1.0 MiB" in report
    for private in [tmp,"12345678901234567","secret","private_file",".hidden"]:
        assert private not in report
print("OK")
