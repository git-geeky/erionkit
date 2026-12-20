"""Writes a Mudlet 5.1.2 profile folder: current/<save>.xml (host settings + the ErionKit loader script), url, port.

The <Host> block is taken from a profile Mudlet 5.1.2 saved itself (host_template.xml, with its name, server and port replaced), so every attribute has
a value Mudlet wrote; only the name, server, installed packages and the right border are changed."""
import html, os, re, struct, sys

HERE = os.path.dirname(os.path.abspath(__file__))

LOADER = r'''-- ErionKit loader: the kit lives in this profile's folder (erionkit/*.lua) and keeps its data there too.
local home = getMudletHomeDir():gsub("\\", "/")
if not package.path:find(home .. "/?/init.lua", 1, true) then
  package.path = home .. "/?.lua;" .. home .. "/?/init.lua;" .. package.path
end
local ok, err = pcall(function() require("erionkit").start() end)
if not ok then cecho("\n<red>[ErionKit] failed to start: " .. tostring(err) .. "\n") end
'''


def host_block(name, url, port):
    s = open(os.path.join(HERE, "host_template.xml"), encoding="utf-8").read()
    s = re.sub(r"<name>.*?</name>", "<name>%s</name>" % html.escape(name), s, count=1)
    s = re.sub(r"<mInstalledPackages>.*?</mInstalledPackages>", "<mInstalledPackages />", s, count=1, flags=re.S)
    s = re.sub(r"<url>.*?</url>", "<url>%s</url>" % html.escape(url), s, count=1)
    s = re.sub(r"<port>.*?</port>", "<port>%d</port>" % port, s, count=1)
    s = re.sub(r"<borderRightWidth>.*?</borderRightWidth>", "<borderRightWidth>0</borderRightWidth>", s, count=1)
    s = s.replace('mHaveMapperScript="no"', 'mHaveMapperScript="yes"')
    return s


def script(name, code):
    return ('\t\t\t<Script isActive="yes" isFolder="no">\n\t\t\t\t<name>%s</name>\n\t\t\t\t<packageName />\n'
            '\t\t\t\t<script>%s</script>\n\t\t\t\t<eventHandlerList />\n\t\t\t</Script>\n') % (
        html.escape(name), html.escape(code, quote=False))


def profile_xml(name, url, port, scripts):
    body = "".join(script(n, c) for n, c in scripts)
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE MudletPackage>\n<MudletPackage version="1.001">\n'
            '\t<HostPackage>\n\t\t' + host_block(name, url, port) + '\n\t</HostPackage>\n'
            '\t<TriggerPackage />\n\t<TimerPackage />\n\t<AliasPackage />\n\t<ActionPackage />\n'
            '\t<ScriptPackage>\n\t\t<ScriptGroup isActive="yes" isFolder="yes">\n\t\t\t<name>ErionKit</name>\n'
            '\t\t\t<packageName />\n\t\t\t<script />\n\t\t\t<eventHandlerList />\n' + body +
            '\t\t</ScriptGroup>\n\t</ScriptPackage>\n\t<KeyPackage />\n'
            '\t<VariablePackage>\n\t\t<HiddenVariables />\n\t</VariablePackage>\n</MudletPackage>\n')


def write_profile(profiles_dir, name, url, port, scripts, save_name="2026-01-01#00-00-00.xml"):
    pdir = os.path.join(profiles_dir, name)
    os.makedirs(os.path.join(pdir, "current"), exist_ok=True)
    with open(os.path.join(pdir, "current", save_name), "w", encoding="utf-8", newline="\n") as f:
        f.write(profile_xml(name, url, port, scripts))
    for key, val in (("url", url), ("port", str(port)), ("description", "Erion MUD with ErionKit (necromancer)")):
        with open(os.path.join(pdir, key), "wb") as f:
            f.write(qstring(val))
    return pdir


def qstring(text):
    """A QString as QDataStream (Qt 5.12 format) writes it: the byte length, then UTF-16BE. Mudlet stores each
    connection detail (url, port, description...) of a profile in its own file this way."""
    data = text.encode("utf-16-be")
    return struct.pack(">I", len(data)) + data


if __name__ == "__main__":
    out, name, url, port = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    print(write_profile(out, name, url, port, [("ErionKit loader", LOADER)]))
