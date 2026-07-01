# HackRF ZMQ Transmit Path (`hackrf/`)

HackRF One support for the **cmas-pws-4g-dragonos** CMAS/ETWS add-on. It reuses
the **existing system srsRAN 4G (v23.4.0)** built with ZeroMQ — nothing here
rebuilds or modifies srsRAN, `/usr/local/bin/srsenb`, `/usr/local/bin/srsepc`,
`/usr/local/lib/libsrsran_*`, or `/etc/srsran/`.

> ⚠️ **FOR AUTHORIZED SECURITY RESEARCH ONLY.** Broadcasting CMAS/ETWS alerts
> over the air is illegal outside a sealed RF environment. Transmit only inside
> a **Faraday cage** using a **test PLMN** (this box: `001-01`).

---

## How it works

The HackRF has no native srsRAN RF driver, so srsENB transmits its baseband
I/Q over a ZeroMQ socket and a small bridge feeds those samples to the HackRF:

```
┌──────────┐   ZMQ REQ/REP (TCP)    ┌────────────────────────┐   stdin    ┌────────────────┐   USB    ┌────────┐
│  srsENB  │ ─────────────────────→ │ zmq_to_hackrf_pipe.py  │ ─────────→ │ hackrf_transfer│ ───────→ │ HackRF │ ─→ air
│  (zmq)   │  complex<float> @ srate│  complex64 → int8 I/Q  │  int8 I/Q  │   -t -          │          │   TX   │
└──────────┘   tx_port :2000        └────────────────────────┘            └────────────────┘          └────────┘
```

- srsENB exposes its transmit port as a ZMQ **REP** server on `tcp://127.0.0.1:2000`.
- The bridge is the ZMQ **REQ** client: it requests a buffer, receives
  `complex64` samples, converts them to interleaved signed 8-bit I/Q, and
  writes them to stdout.
- `hackrf_transfer -t -` reads that int8 I/Q on stdin and transmits it.
- The HackRF sets the **RF frequency**; srsENB only produces baseband, so its
  `[rf] tx_gain`/`dl_earfcn` are not the on-air frequency in this mode.

## Files

| File | Purpose |
|------|---------|
| `zmq_to_hackrf_pipe.py` | **Primary** bridge: srsENB ZMQ → int8 I/Q → stdout (needs only `pyzmq`+`numpy`). |
| `zmq_to_hackrf.py` | Optional all-Python bridge using `python_hackrf` (no `hackrf_transfer`). |
| `hackrf_tx.sh` | HackRF transmit stage: runs the bridge piped into `hackrf_transfer`. |
| `hackrf_check.sh` | Preflight/diagnostics (HackRF, python deps, srsenb, ZMQ port). |
| `requirements.txt` | Python deps (`pyzmq`, `numpy`; optional `python_hackrf`). |

## DragonOS defaults (this box)

| Parameter | Value |
|-----------|-------|
| PLMN | `001-01` (mcc=001, mnc=01) |
| Test IMSI | `001010123456789` |
| ZMQ tx_port | `tcp://127.0.0.1:2000` |
| `base_srate` / sample rate | `11.52e6` (HackRF `-s 11520000`) |
| Frequency | EARFCN **650 (Band 2) → 1935.0 MHz** (set by `hackrf_transfer`) |
| CMAS default message | `Message from your supreme leader. Trust me. tinyurl.com/yc56djp8` |
| CMAS message id | `0x1112` (Presidential) |

The frequency is HackRF-controlled, so it is matched to the project's USRP
default band (Band 2 / EARFCN 650) for consistency. `hackrf_tx.sh` derives the
frequency from the EARFCN, or you can pass an explicit `-f <Hz>`.

## Usage

`hackrf_tx.sh` drives only the HackRF side. Start srsEPC/srsENB (with the
`config/enb_hackrf.conf` ZMQ profile) first using the project's
`scripts/`/`bin/` commands, then:

```bash
# defaults: EARFCN 650 (1935 MHz), 11.52 Msps, TX VGA 47 dB, amp on
sudo /usr/src/cmas-pws-4g-dragonos/hackrf/hackrf_tx.sh

# explicit frequency / different band / gain
sudo hackrf_tx.sh --freq 739000000          # Band 12 example
sudo hackrf_tx.sh --earfcn 600 --gain 40    # Band 2
```

Order does not matter: the bridge waits for the ZMQ port and keeps retrying, so
you can launch `hackrf_tx.sh` before or after srsENB.

Run the bridge by hand if you want to wire the pipe yourself:

```bash
python3 zmq_to_hackrf_pipe.py --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \
  | hackrf_transfer -t - -f 1935000000 -s 11520000 -x 47 -a 1
```

Diagnostics:

```bash
/usr/src/cmas-pws-4g-dragonos/hackrf/hackrf_check.sh
```

### Options (`hackrf_tx.sh`)

| Flag | Env var | Default | Meaning |
|------|---------|---------|---------|
| `-f, --freq HZ` | `FREQ_HZ` | (from EARFCN) | TX frequency in Hz |
| `-e, --earfcn N` | `EARFCN` | `650` | DL EARFCN → frequency |
| `-s, --srate HZ` | `SRATE_HZ` | `11520000` | Sample rate; must equal `base_srate` |
| `-x, --gain DB` | `TX_VGA_GAIN` | `47` | HackRF TX VGA gain (0–47) |
| `-a, --amp 0\|1` | `AMP_ENABLE` | `1` | HackRF RF amplifier |
| `-p, --port URI` | `ZMQ_TX_PORT` | `tcp://127.0.0.1:2000` | srsENB ZMQ tx_port |
| `--fixed-scale F` | `FIXED_SCALE` | `0` (auto) | Constant I/Q scale vs. auto peak-normalise |

Auto-frequency EARFCN bands: 1, 2, 3, 4, 5, 7, 8, 12, 13, 25, 66.

## Integration contract (for the rest of the project)

The `config/`, `scripts/`/`bin/`, and `cmas-menu` parts must line up with these:

1. **ZMQ port** — srsENB `[rf] device_args` must include
   `tx_port=tcp://127.0.0.1:2000`. The bridge connects there as a REQ client.
2. **Sample rate** — `base_srate` in `device_args` MUST equal the HackRF `-s`
   rate. Mismatch = wrong on-air bandwidth / unreadable cell. Default `11.52e6`.
3. **Device** — `device_name = zmq`. (`tx_gain`/`rx_gain` are ignored on air.)
4. **Frequency** — set on the HackRF side (`-f`/`--earfcn`), not in `enb.conf`.
   Default tracks the project Band 2 / EARFCN 650 → 1935 MHz.
5. **Start order** — start srsEPC, then srsENB (binds port 2000), then
   `hackrf_tx.sh`. Reverse order also works (bridge retries).
6. **Logs** — bridge status and `hackrf_transfer` output go to the terminal /
   the caller's redirection (e.g. `/tmp/hackrf_cmas.log`, `/tmp/bridge_cmas.log`).
7. **Stop** — `hackrf_tx.sh` cleans up its own `hackrf_transfer` and bridge on
   exit; a project-wide stop should additionally `pkill -x srsenb srsepc`.

Example `config/enb_hackrf.conf` `[rf]` section this path expects:

```ini
[rf]
device_name = zmq
device_args = tx_port=tcp://127.0.0.1:2000,base_srate=11.52e6
```

## Requirements

- System srsRAN 4G v23.4.0 with the ZMQ RF plugin (`libsrsran_rf_zmq.so`) — already present.
- `hackrf_transfer` / `hackrf_info` (hackrf tools) — already present on DragonOS.
- Python 3 with `pyzmq` and `numpy` (`pip3 install -r requirements.txt`).
- HackRF One + antenna, inside a Faraday cage.

## Troubleshooting

- **`HackRF not detected`** — `lsusb | grep HackRF`; run as root or add your
  user to `plugdev`; re-seat USB.
- **Bridge prints `timeout, waiting for srsENB`** — srsENB is not up or not
  bound to port 2000. Check `ss -tlnp | grep 2000` and the eNB log.
- **Phone sees no cell / garbled** — confirm `base_srate` matches HackRF `-s`
  (both `11.52e6` by default) and that the phone supports the chosen band.
- **Underflow `U` from `hackrf_transfer`** — CPU can't keep the pipe full;
  lower `n_prb` / sample rate, or reduce other load.
- **Too hot / clipping** — lower `--gain`; for a steadier envelope try
  `--fixed-scale` (e.g. `0.4`) instead of auto peak-normalisation.
