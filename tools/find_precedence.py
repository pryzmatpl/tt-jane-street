p = "/nix/store/anc7k0s75wrmbynjvzxp6dbv080xgj07-python3.14-librelane-3.1.0rc1/lib/python3.14/site-packages/librelane/config/config.py"
lines = open(p).read().splitlines()
for n, l in enumerate(lines, 1):
    if "__process_variable_list" in l or "__get_pdk_config" in l or "pdk_config" in l.lower() or "raw.update" in l or "pdk_raw" in l:
        print(n, l.rstrip())
print("---- context around each __process_variable_list call ----")
for n, l in enumerate(lines, 1):
    if "__process_variable_list(" in l and "def " not in l:
        print("==== around line", n)
        print("\n".join(lines[max(0, n-14):n+6]))
