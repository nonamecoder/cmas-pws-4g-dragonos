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
| SIM database | Stock srsRAN `/etc/srsran/user_db.csv` (`config/user_db.csv.example` ships in the repo) |
| USRP carrier | EARFCN `650` → DL 1935.0 MHz / UL 1855.0 MHz, Band 2 FDD |
| HackRF ZMQ tx_port | `tcp://127.0.0.1:2000` |
| HackRF/eNB sample rate | `base_srate = 11.52e6` == `hackrf_transfer -s 11520000` |
| CMAS message | `WIRELESS EMERGENCY ALERT - DRAGONOS` |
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
| `install.sh` | install | Links `cmas4g-*` (plus legacy `cmas-*` aliases) into `/usr/local/bin`, runs static self-tests. Must NOT build srsRAN. |
| `bin/cmas4g-menu` | UX | Interactive menu (start/stop, message, type, serials, band, PLMN, RF backend, logs, tests, verify). |
| `bin/` | commands | `cmas4g-*` shortcuts installed to `/usr/local/bin`. |
| `config/` | RF + core + SIB | `enb.conf`, `enb_usrp.conf`, `enb_hackrf.conf`, `epc.conf`, `sib.conf`, `rr.conf`, `rb.conf`, `user_db.csv.example`, band switching. |
| `hackrf/` | HackRF path | `zmq_to_hackrf_pipe.py` (primary), `zmq_to_hackrf.py` (optional all-python), `hackrf_tx.sh`, `hackrf_check.sh`, `requirements.txt`, `README.md`. |
| `scripts/` | orchestration | start/stop/verify/update/monitor helpers. |
| `docs/` | documentation | This directory. |
| `tests/` | self-tests | `run-tests.sh` + `test_*.sh` + `lib.sh`. |

## Config contract (what the parts must agree on)

1. **PLMN** `001-01` — `mcc`/`mnc` in the eNB config(s) **and** `epc.conf`.
   The HSS database is the stock srsRAN `/etc/srsran/user_db.csv`; add an IMSI
   with the matching `00101...` prefix there.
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
6. **Runtime artifacts** — stdout logs at `/tmp/cmas_enb.log`,
   `/tmp/cmas_epc.log`, `/tmp/cmas_hackrf.log`; srsRAN file logs `/tmp/enb.log`,
   `/tmp/epc.log`; MAC PCAP `/tmp/enb_mac.pcap`. Stop = `pkill -x srsenb srsepc`
   (+ `hackrf_transfer` for the HackRF path).

The tests in `tests/` encode this contract; if you change a default, update both
`config/` and `tests/` (and these docs).

## Commands (installed by `install.sh`)

| Command | Underlying script |
|---------|-------------------|
| `cmas4g-menu`   | `scripts/cmas4g-menu.sh` |
| `cmas4g-start [usrp\|hackrf]` | `scripts/start_cmas.sh` (self-contained: bumps the serial, starts srsepc + srsenb directly; `hackrf` adds the `hackrf/hackrf_tx.sh` TX stage) |
| `cmas4g-stop`   | `scripts/stop_cmas.sh` |
| `cmas4g-restart [usrp\|hackrf]` | `bin/cmas4g-restart` (stop + start via `scripts/cmas_common.sh`) |
| `cmas4g-verify` | `scripts/verify_cmas.sh` |
| `cmas4g-test`   | `tests/run-tests.sh` |

(Names may vary slightly by `install.sh`; docs list both the `cmas4g-*` form and
the `scripts/*.sh` form.  There are no generic `cmas-*` aliases — everything is
prefixed `cmas4g-*` to avoid confusion with the separate 5G stack.)

## Testing

`tests/run-tests.sh` runs layered checks:

- `test_layout.sh` — directory/exe presence, shell/python syntax of shipped scripts.
- `test_config.sh` — PLMN, IMSI, EARFCN, SIB12 block + scheduling, message id +
  length, `set_plmn` round-trip (temp copies).
- `test_serial.sh` — serial-number auto-increment (per-type bases, 10-bit
  update-number wrap 1023→0, per-type independence) against temp state.
- `test_bands.sh` — EARFCN helpers and `switch_band.sh` presets/explicit/errors
  against a temp config dir.
- `test_srsran.sh` — system srsRAN present, SIB12-capable, invariants intact.
- `test_hackrf.sh` — ZMQ port/sample-rate contract, bridge present, bridge
  int8 data path, bridge capture mode (ZMQ loopback), `hackrf_transfer` RX.
- `test_runtime.sh` — (only if services are up) processes, S1, SIB12 activity.

Static checks (`--static`) are safe to run anywhere; they touch no radio.

## Known cross-component notes

- The optional `hackrf/zmq_to_hackrf.py` (all-Python path) takes `--freq` in Hz
  (default 1935e6 = the project Band 2 / EARFCN 650 carrier); it has no
  `--earfcn` flag. The primary pipe bridge + `hackrf_tx.sh` derive the
  frequency from the EARFCN for you.

## Roadmap ideas

- Multi-segment SIB12 (messages > 93 chars).
- ETWS SIB10/SIB11 primary/secondary notification.
- 5G NR SIB8 (NR PWS).
- Automated over-the-cage decode check in `test_runtime.sh`.
