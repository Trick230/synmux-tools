import glob, hashlib, os, re, statistics, subprocess, time
ff = os.path.abspath("ff/ffmpeg.exe")
exes = {"rarewares": glob.glob("rare/**/opusenc.exe", recursive=True)[0], "clang": "clang/opusenc.exe", "msvc": "msvc/opusenc.exe"}
exes = {n: os.path.abspath(p) for n, p in exes.items() if os.path.exists(p)}
print(open(os.devnull).read(), subprocess.run(["wmic", "cpu", "get", "name"], capture_output=True, text=True).stdout.split("\n")[2:3] if os.path.exists(r"C:\Windows\System32\wbem\wmic.exe") else os.environ.get("PROCESSOR_IDENTIFIER"))
for n, p in exes.items():
    said = subprocess.run([p, "--version"], capture_output=True, text=True).stdout.split("\n")[0]
    print(n, os.path.getsize(p), said)
music = ("aevalsrc='0.2*sin(2*PI*(220+55*floor(mod(t*2,8)))*t)*exp(-3*mod(t,0.5))+0.15*sin(2*PI*(440+110*floor(mod(t*3,5)))*t)*exp(-5*mod(t,0.333))"
         "+0.1*sin(2*PI*3000*t+4*sin(2*PI*5*t))|0.2*sin(2*PI*(330+66*floor(mod(t*2,6)))*t)*exp(-3*mod(t,0.5))+0.1*sin(2*PI*110*t)':s=48000:d=600[m];"
         "anoisesrc=c=pink:a=0.15:r=48000:d=600:seed=7,tremolo=f=4:d=0.8,aformat=channel_layouts=stereo[n];[m][n]amix=normalize=0")
subprocess.run([ff, "-v", "error", "-y", "-filter_complex", music, "-c:a", "pcm_f32le", "in.wav"], check=True)
subprocess.run([ff, "-v", "error", "-y", "-i", "in.wav", "-t", "120", "-af", "pan=5.1|FL=FL|FR=FR|FC=0.5*FL+0.5*FR|LFE=0.3*FL|BL=0.6*FR|BR=0.6*FL", "-c:a", "pcm_f32le", "in6.wav"], check=True)
def level(a, b):
    text = subprocess.run([ff, "-nostdin", "-hide_banner", "-i", a, "-i", b, "-lavfi", "[1:a]volume=-1[n];[0:a][n]amix=normalize=0,volumedetect", "-f", "null", "-"], capture_output=True, text=True).stderr
    return re.search(r"mean_volume: ([-0-9.]+)", text)[1]
for wav, rates in (("in.wav", (128, 192)), ("in6.wav", (384,))):
    for rate in rates:
        times = {n: [] for n in exes}
        for turn in range(6):
            for n in (list(exes) if turn % 2 else list(exes)[::-1]):
                with open(wav, "rb") as f:
                    began = time.perf_counter()
                    subprocess.run([exes[n], "--quiet", "--ignorelength", "--bitrate", str(rate), "-", f"{n}.opus"], stdin=f, check=True)
                    times[n].append(time.perf_counter() - began)
        for n in exes:
            print(f"{wav} {rate}: {n:9} median {statistics.median(times[n]):.2f} s, best {min(times[n]):.2f} s, {os.path.getsize(n + '.opus')} bytes, "
                  f"{level(n + '.opus', wav)} dB from the source, {level(n + '.opus', 'rarewares.opus')} dB from RareWares", flush=True)
# again
# and again
