# Documentation index — cmas-pws-4g-dragonos

Portable CMAS/ETWS broadcast add-on for DragonOS, built on the **existing**
system srsRAN 4G (v23.4.0, ZeroMQ). Start here, then jump to the guide you need.

## Read this first

- [`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md) — **mandatory.** Faraday cage, test
  PLMN only, legal exposure. Do not transmit until you have read it.

## Guides

| Guide | When to use it |
|-------|----------------|
| [`QUICKSTART.md`](QUICKSTART.md)        | Get a CMAS alert on the air in minutes (USRP or HackRF). |
| [`USRP_B210_GUIDE.md`](USRP_B210_GUIDE.md) | USRP B210 over UHD — the default test path on this box. |
| [`HACKRF_GUIDE.md`](HACKRF_GUIDE.md)    | HackRF via the srsENB ZMQ → `hackrf_transfer` bridge. |
| [`HACKRF_CAPTURE.md`](HACKRF_CAPTURE.md) | Record the HackRF transmission to a replayable `.bin` I/Q capture. |
| [`CMAS_SIB12.md`](CMAS_SIB12.md)        | What SIB12 is, message IDs, encoding, how srsENB broadcasts it. |
| [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) | Cell not seen, no alert, ZMQ stalls, S1 not up, etc. |
| [`AI_CONTEXT.md`](AI_CONTEXT.md)        | Full technical spec, file map, invariants — for maintainers/agents. |

## The 30-second model

1. `srsEPC` provides a minimal LTE core (MME/HSS/SPGW) with the default test PLMN `001-01`.
2. `srsENB` brings up one LTE cell and, because `config/sib.conf` defines a
   `sib12` block and `config/sib.conf`'s `sib1` schedules SIB12
   (`si_mapping_info = [ 12 ]`), it broadcasts a real **SIB12 CMAS warning**.
3. A CMAS-capable handset camped on the cell decodes SIB12 and shows the alert
   (`WIRELESS EMERGENCY ALERT - DRAGONOS`, message id `0x1112`).
4. RF reaches the handset either directly from a **USRP B210** or from a
   **HackRF** fed by the srsENB ZMQ output.

> **SIM credentials:** This add-on uses the stock srsRAN user database at
> `/etc/srsran/user_db.csv`. Add your programmable SIM's IMSI/Ki/OPc there; the
> repo ships only `config/user_db.csv.example` so private keys are never in Git.

## Key paths and defaults

| Thing | Value |
|-------|-------|
| Project root              | `/usr/src/cmas-pws-4g-dragonos` |
| System srsRAN binaries    | `/usr/local/bin/srsenb`, `/usr/local/bin/srsepc` (v23.4.0, **untouched**) |
| Project configs           | `/usr/src/cmas-pws-4g-dragonos/config/` |
| Stock srsRAN configs      | `/etc/srsran/` (**not modified** by this add-on) |
| eNB stdout log            | `/tmp/cmas_enb.log` (srsENB file log: `/tmp/enb.log`) |
| EPC stdout log            | `/tmp/cmas_epc.log` (srsEPC file log: `/tmp/epc.log`) |
| HackRF TX stage log       | `/tmp/cmas_hackrf.log` |
| MAC PCAP                  | `/tmp/enb_mac.pcap` |
| PLMN / IMSI               | `001-01` / add your SIM to `/etc/srsran/user_db.csv` |
| USRP carrier              | EARFCN `650` → DL 1935 MHz (Band 2 FDD) |
| HackRF ZMQ                | `tcp://127.0.0.1:2000`, base_srate `11.52e6` |
| CMAS message id           | `0x1112` (Presidential Alert) |

## Commands installed by `install.sh`

These are thin shortcuts (in `/usr/local/bin`) over the scripts in `scripts/`:

| Command | Does |
|---------|------|
| `cmas4g-menu`   | interactive control menu (start/stop, message, type, serials, band, PLMN, RF backend, logs, verify) |
| `cmas4g-start [usrp\|hackrf]` | start srsEPC + srsENB with the SIB12 CMAS config (default `usrp`) |
| `cmas4g-stop`   | stop srsENB and srsEPC (+ HackRF TX stage) |
| `cmas4g-restart [usrp\|hackrf]` | restart the base station, optionally switching RF mode |
| `cmas4g-verify` | audit install/config/SIB12/process state (non-zero exit on failure; no on-air decode) |
| `cmas4g-test`   | run the self-test suite (`tests/run-tests.sh`) |

> Exact command names come from `install.sh` / `bin/`.  All 4G commands use the
> `cmas4g-*` prefix so they are not confused with the separate 5G `cmas5g-*`
> stack. There are no generic `cmas-*` aliases. If a shortcut is not on your
> `PATH`, call the matching `scripts/*.sh` directly — the docs list both forms.

## Verifying / testing

```bash
sudo tests/run-tests.sh            # full suite: layout + config + srsRAN + hackrf + runtime
tests/run-tests.sh --static        # config/layout checks only (no radio, safe anywhere)
tests/run-tests.sh --runtime       # only the "is it actually transmitting" checks
```

See [`../tests/README.md`](../tests/README.md) for details.
