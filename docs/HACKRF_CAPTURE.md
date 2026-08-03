# HackRF `.bin` capture workflow (record & replay)

The ZMQ bridge (`hackrf/zmq_to_hackrf_pipe.py`) converts srsENB baseband into
**interleaved signed 8-bit I/Q** — the exact native format `hackrf_transfer`
uses. Redirecting that stream to a file gives you a `.bin` capture you can:

- **replay** later with only `hackrf_transfer` (no srsEPC/srsENB running),
- **analyze** offline (`inspectrum`, `hackrf_transfer` to a second SDR, etc.),
- **archive** alongside the `sib.conf` that produced it (proof-of-concept).

> Same rules as transmitting live: replay radiates a real CMAS cell. Faraday
> cage / authorized research only — see [`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md).

## Format and sizing

| Parameter | Value |
|-----------|-------|
| Format | int8 I/Q interleaved (2 bytes per complex sample) |
| Default rate | `11.52e6` sps (= eNB `base_srate`, = replay `-s 11520000`) |
| Bandwidth | **10 MHz LTE** (`n_prb = 50` in `config/enb_hackrf.conf`) — the configuration that reliably triggers CMAS alerts on the Pixel 7 |
| Data rate | `11.52e6 × 2` = **23.04 MB/s** |
| 30 s capture | `691,200,000` bytes (~659 MiB) |

Duration of any capture: `seconds = bytes / (2 × sample_rate)`.

## 1. Start the cell on the ZMQ profile

With a HackRF attached (full TX path):

```bash
sudo cmas4g-start hackrf        # srsEPC + srsENB(ZMQ) + hackrf_tx.sh
```

Without HackRF hardware (capture-only, **nothing goes on the air**):

```bash
sudo scripts/start_epc.sh
sudo CMAS_RF_MODE=hackrf scripts/start_enb.sh
```

> Note: `cmas4g-start hackrf` aborts the start when no HackRF is detected (the
> TX stage is considered fatal). For a hardware-less capture, start the two
> services directly as above — the ZMQ radio needs no SDR.
>
> The TX-only ZMQ profile (`config/enb_hackrf.conf`) deliberately sets **no
> `rx_port`**: with an un-served uplink port the eNB PHY stalls after ~3
> frames and the downlink stops (the old `rx_port=...:2001` config did exactly
> that — see the "Real example" in §3). Leaving `rx_port` out disables the
> zmq receiver so the downlink flows continuously.

## Convenience commands

Two wrappers now automate this workflow:

```bash
# Capture 30 s of srsENB ZMQ I/Q to hackrf-tx-files/ (with JSON sidecar)
sudo cmas4g-generate-bin "TEST ALERT MESSAGE" 30

# Use a specific 16-bit CMAS serial (decimal or 0x...) instead of auto-advancing
sudo cmas4g-generate-bin --serial 0x1234 "CUSTOM ALERT MESSAGE" 30

# Loop a saved file on the HackRF (interactive picker, or pass the file)
sudo cmas4g-transmit-bin
sudo cmas4g-transmit-bin /usr/src/cmas-pws-4g-dragonos/hackrf-tx-files/cmas4g_*.bin -y
```

A known-good research waveform is shipped in `hackrf-tx-files/` and reliably
triggers CMAS alerts on the Pixel 7 when looped.

## 2. Record the capture

**Option A — use the wrapper (recommended):**

```bash
sudo cmas4g-generate-bin "message text" 30
```

Files land in `/usr/src/cmas-pws-4g-dragonos/hackrf-tx-files/` with a `.json`
sidecar.

**Option B — record manually** (no HackRF needed, no RF):

```bash
cd /usr/src/cmas-pws-4g-dragonos
python3 hackrf/zmq_to_hackrf_pipe.py \
    --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \
    --output vibe_hackrf_0xAFFF.bin --max-seconds 30
```

`-o/--output` writes the int8 stream to the file with buffered I/O, and
`--max-seconds 30` stops cleanly at exactly 30 s of **signal** (sample
count, not wall clock) — no `timeout` guesswork and no truncated tail.
Plain stdout redirection (`> file.bin`) still works too; the two are
equivalent byte streams.

**Option B — record while transmitting** (tee the live stream):

```bash
python3 hackrf/zmq_to_hackrf_pipe.py --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \
  | tee vibe_hackrf_0xAFFF.bin \
  | hackrf_transfer -t - -f 1935000000 -s 11520000 -x 47 -a 1
```

Save the config that produced the capture next to it — the file name should
carry the alert serial so you can tell captures apart:

```bash
cp config/sib.conf sib_vibe_hackrf_0xAFFF.conf
```

Convention used on this box: `<tag>_hackrf_<serial>.bin` +
`sib_<tag>_hackrf_<serial>.conf` (e.g. `vibe_hackrf_0xAFFF.bin`).

## 3. Verify the capture

```bash
ls -l vibe_hackrf_0xAFFF.bin
python3 -c 'import os; b=os.path.getsize("vibe_hackrf_0xAFFF.bin"); \
    print(f"{b/2/11.52e6:.1f} s of signal")'
inspectrum vibe_hackrf_0xAFFF.bin     # set rate 11520000; look for the LTE grid + SIB bursts
```

**Wall-clock seconds ≠ signal seconds.** If the CPU can't keep up, the bridge
delivers fewer than 11.52 M samples per wall-clock second and the capture is
shorter (in signal time) than the recording window. The bridge logs the truth
every 5 s on stderr:

```
[zmq->hackrf] 1234 frames, 40.32M samples (3.5s signal)
```

Trust the sample count. For a full-rate 30 s capture you need the whole
691.2 MB. If you underrun: set the CPU governor to `performance`, close other
SDR tools, or reduce `n_prb`/`base_srate` (and use the matching `-s` on replay).

Real example: `~/Desktop/cmas_30sec.bin` is 83,934,720 bytes → **3.6 s** of
signal at 11.52 Msps. That capture stalled after ~3.6 s because the old
`enb_hackrf.conf` set `rx_port=tcp://127.0.0.1:2001` (with nothing feeding
the uplink) plus `fail_on_disconnect=true`: every PHY cycle then blocked 1 s
on the empty uplink ring and escalated to a hard radio RX error, so the eNB
stopped serving the TX REP socket after a few subframes. **Fixed** (July
2026): `device_args` no longer sets `rx_port` on the TX-only profile (the
zmq receiver is disabled and returns zeros immediately), and the bridge
resends after reply timeouts on the same socket (`REQ_RELAXED`) instead of
disconnecting/reconnecting. Continuous ≥ 30 s captures now work; verified
35.0 s / 806.4 MB byte-exact against live srsENB over ZMQ loopback (no RF).

## 4. Replay (HackRF only, no srsRAN)

**Using the wrapper:**

```bash
sudo cmas4g-transmit-bin          # interactive file picker
sudo cmas4g-transmit-bin /usr/src/cmas-pws-4g-dragonos/hackrf-tx-files/cmas4g_*.bin -y
```

**Using `hackrf_transfer` directly:**

```bash
hackrf_transfer -t vibe_hackrf_0xAFFF.bin -f 1935000000 -s 11520000 -x 47 -a 1
```

- The file **loops automatically** until Ctrl+C.
- `-s` must equal the recorded rate (`11520000`). `-f` may differ from the
  recording setup — baseband is frequency-agnostic — as long as the handset
  supports the band.
- The replayed SIB12 carries the `serial_num` frozen in the capture. A phone
  that already displayed that `(message_id, serial_num)` pair **ignores the
  replay**. Use a fresh serial for every test:
  - `cmas4g-generate-bin` auto-advances the serial unless you pass `--serial`.
  - `cmas4g-start` auto-advances the serial on every start.
  - You can also hand-edit `serial_num` in `config/sib.conf` before recording.

## 5. RX-side alternative (second SDR)

With a second HackRF (or any RX SDR) you can record the on-air signal directly
while the cell transmits:

```bash
timeout 30 hackrf_transfer -r rx_cmas.bin -f 1935000000 -s 11520000
```

Same format, same sizing math. This validates the whole TX chain (srsENB →
bridge → HackRF → antenna) instead of just the baseband.

## Stop / cleanup

```bash
sudo cmas4g-stop      # srsENB + srsEPC + any hackrf_transfer/bridge
```

Captures are large (23 MB/s); record to a filesystem with room and delete
stale `.bin` files when done.
