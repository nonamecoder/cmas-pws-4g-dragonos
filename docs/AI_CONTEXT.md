# AI / maintainer context — cmas-pws-4g-dragonos

Single-file technical spec for anyone (human or agent) extending this add-on.
Read [`CMAS_SIB12.md`](CMAS_SIB12.md) for the SIB12 detail and
[`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md) before running anything.

## What this is

A portable CMAS/ETWS broadcast add-on for DragonOS that drives the **already
installed** system srsRAN 4G (v23.4.0, ZeroMQ-enabled) to broadcast a 4G/LTE
SIB12 CMAS warning message. It targets two RF front ends: USRP B210 (direct UHD)
and HackRF One (via a ZMQ→`hackrf_transfer` bridge).

## Hard invariants (do NOT violate)

The add-on must never rebuild or modify any of:

- `/usr/src/srsRAN_4G/`
- `/usr/local/bin/srsenb`, `/usr/local/bin/srsepc`
- `/usr/local/lib/libsrsran_*`
- `/etc/srsran/` defaults

Everything the add-on needs lives under `/usr/src/cmas-pws-4g-dragonos/`. It
supplies its **own** configs (under `config/`) and passes them explicitly on the
srsenb/srsepc command line; it does not edit the stock `/etc/srsran/*` files.

Verified capability: the installed `srsenb` already supports SIB12 — it contains
a `parse_sib12` parser and the `message_id` / `serial_num` /
`data_coding_scheme` / `warning_message` config fields. **No srsRAN patch is
needed**; the add-on is configuration + orchestration only.

## Default parameters (this DragonOS box)

| Key | Value |
|-----|-------|
| PLMN | MCC `001`, MNC `01` (`001-01`) |
| Test IMSI | `001010123456789` (in `config/user_db.csv`) |
| USRP carrier | EARFCN `650` → DL 1935.0 MHz / UL 1855.0 MHz, Band 2 FDD |
| HackRF ZMQ tx_port | `tcp://127.0.0.1:2000` |
| HackRF/eNB sample rate | `base_srate = 11.52e6` == `hackrf_transfer -s 11520000` |
| CMAS message | `Message from your supreme leader. Trust me. tinyurl.com/yc56djp8` |
| CMAS message id | `0x1112` (Presidential) |

EARFCN↔frequency (Band 2): `DL = 1930 + 0.1·(EARFCN − 600)` MHz.

## Architecture

```
                config/sib.conf (sib12 block + sib1 schedules SIB12)
                                  |
        config/epc.conf  --->  srsEPC  (MME/HSS/SPGW, PLMN 001-01)
                                  | S1AP
   config/enb_usrp.conf  --->  srsENB  --->  USRP B210 (UHD)      ----> air
   config/enb_hackrf.conf -->  srsENB(zmq) -> ZMQ :2000
                                            -> hackrf/zmq_to_hackrf_pipe.py
                                            -> hackrf_transfer -t -  ----> air
```

Both RF paths broadcast the identical SIB12 defined once in `config/sib.conf`.

## Repository map

| Path | Owner concern | Notes |
|------|---------------|-------|
| `install.sh` | install | Copies configs, links `cmas-*` into `/usr/local/bin`. Must NOT build srsRAN. |
| `cmas-menu` | UX | Interactive menu (start/stop/message/band/verify/logs). |
| `bin/` | commands | `cmas-*` shortcuts installed to `/usr/local/bin`. |
| `config/` | RF + core + SIB | `enb.conf`, `enb_usrp.conf`, `enb_hackrf.conf`, `epc.conf`, `sib.conf`, `rr.conf`, `rb.conf`, `user_db.csv`, band switching. |
| `hackrf/` | HackRF path | `zmq_to_hackrf_pipe.py` (primary), `zmq_to_hackrf.py` (optional all-python), `hackrf_tx.sh`, `hackrf_check.sh`, `requirements.txt`, `README.md`. |
| `scripts/` | orchestration | start/stop/verify/update/monitor helpers. |
| `docs/` | documentation | This directory. |
| `tests/` | self-tests | `run-tests.sh` + `test_*.sh` + `lib.sh`. |

## Config contract (what the parts must agree on)

1. **PLMN** `001-01` — `mcc`/`mnc` in the eNB config(s) **and** `epc.conf`, and
   the IMSI prefix in `user_db.csv` (`00101...`).
2. **SIB12 present + scheduled** — `config/sib.conf` has a `sib12` block AND its
   `sib1.sched_info` includes `si_mapping_info = [ 12 ]`. Both are required.
3. **SIB12 fields** — `message_id`, `serial_num`, `data_coding_scheme`,
   `warning_message` (note: `warning_message`, not `warning_msg`).
4. **USRP carrier** — `config/enb_usrp.conf` sets `dl_earfcn = 650` and a UHD
   device (`device_name = uhd`/`auto`, B200 `device_args`).
5. **HackRF/ZMQ** — `config/enb_hackrf.conf` `[rf]` is `device_name = zmq`,
   `device_args` containing `tx_port=tcp://127.0.0.1:2000` and
   `base_srate=11.52e6`. The HackRF `-s` MUST equal that `base_srate`. Frequency
   is set on `hackrf_transfer`, not in the eNB config.
6. **Runtime artifacts** — logs at `/tmp/enb.log`, `/tmp/enb_stdout.log`,
   `/tmp/epc.log`; MAC PCAP `/tmp/enb_mac.pcap`. Stop = `pkill -x srsenb srsepc`
   (+ `hackrf_transfer` for the HackRF path).

The tests in `tests/` encode this contract; if you change a default, update both
`config/` and `tests/` (and these docs).

## Commands (installed by `install.sh`)

| Command | Underlying script |
|---------|-------------------|
| `cmas-menu`   | `cmas-menu` / `scripts/...` |
| `cmas-start`  | `scripts/start_epc.sh` + `scripts/start_enb.sh` |
| `cmas-stop`   | `scripts/stop_all.sh` |
| `cmas-verify` | `scripts/verify.sh` |
| `cmas-test`   | `tests/run-tests.sh` |

(Names may vary slightly by `install.sh`; docs list both the `cmas-*` form and
the `scripts/*.sh` form.)

## Testing

`tests/run-tests.sh` runs layered checks:

- `test_layout.sh` — directory/exe presence.
- `test_config.sh` — PLMN, IMSI, EARFCN, SIB12 block + scheduling, message id +
  length.
- `test_srsran.sh` — system srsRAN present, SIB12-capable, invariants intact.
- `test_hackrf.sh` — ZMQ port/sample-rate contract, bridge present.
- `test_runtime.sh` — (only if services are up) processes, S1, SIB12 activity.

Static checks (`--static`) are safe to run anywhere; they touch no radio.

## Known cross-component notes

- The optional `hackrf/zmq_to_hackrf.py` (all-Python path) historically shipped a
  stale `--freq` default (2655 MHz) and comment for EARFCN 3350; the project
  default is now **Band 2 / EARFCN 650 → 1935 MHz**. Always pass `--freq`/
  `--earfcn` explicitly to the all-Python bridge.

## Roadmap ideas

- Multi-segment SIB12 (messages > 93 chars).
- ETWS SIB10/SIB11 primary/secondary notification.
- 5G NR SIB8 (NR PWS).
- Automated over-the-cage decode check in `test_runtime.sh`.
