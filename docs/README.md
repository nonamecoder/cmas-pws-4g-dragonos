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
| [`CMAS_SIB12.md`](CMAS_SIB12.md)        | What SIB12 is, message IDs, encoding, how srsENB broadcasts it. |
| [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) | Cell not seen, no alert, ZMQ stalls, S1 not up, etc. |
| [`AI_CONTEXT.md`](AI_CONTEXT.md)        | Full technical spec, file map, invariants — for maintainers/agents. |

## The 30-second model

1. `srsEPC` provides a minimal LTE core (MME/HSS/SPGW) with PLMN `001-01`.
2. `srsENB` brings up one LTE cell and, because `config/sib.conf` defines a
   `sib12` block and `config/sib.conf`'s `sib1` schedules SIB12
   (`si_mapping_info = [ 12 ]`), it broadcasts a real **SIB12 CMAS warning**.
3. A CMAS-capable handset camped on the cell decodes SIB12 and shows the alert
   (`Message from your supreme leader. Trust me. tinyurl.com/yc56djp8`, message id `0x1112`).
4. RF reaches the handset either directly from a **USRP B210** or from a
   **HackRF** fed by the srsENB ZMQ output.

## Key paths and defaults

| Thing | Value |
|-------|-------|
| Project root              | `/usr/src/cmas-pws-4g-dragonos` |
| System srsRAN binaries    | `/usr/local/bin/srsenb`, `/usr/local/bin/srsepc` (v23.4.0, **untouched**) |
| Project configs           | `/usr/src/cmas-pws-4g-dragonos/config/` |
| Stock srsRAN configs      | `/etc/srsran/` (**not modified** by this add-on) |
| eNB log (file)            | `/tmp/enb.log` |
| eNB stdout log            | `/tmp/enb_stdout.log` (a.k.a. `/tmp/enb_output.log`) |
| EPC log                   | `/tmp/epc.log` |
| MAC PCAP                  | `/tmp/enb_mac.pcap` |
| PLMN / IMSI               | `001-01` / `001010123456789` |
| USRP carrier              | EARFCN `650` → DL 1935 MHz (Band 2 FDD) |
| HackRF ZMQ                | `tcp://127.0.0.1:2000`, base_srate `11.52e6` |
| CMAS message id           | `0x1112` (Presidential Alert) |

## Commands installed by `install.sh`

These are thin shortcuts (in `/usr/local/bin`) over the scripts in `scripts/`:

| Command | Does |
|---------|------|
| `cmas-menu`   | interactive control menu (start/stop/change message/band/verify) |
| `cmas-start`  | start srsEPC + srsENB with the SIB12 CMAS config |
| `cmas-stop`   | stop srsENB and srsEPC |
| `cmas-verify` | check that the cell is up and SIB12/CMAS is being broadcast |
| `cmas-test`   | run the self-test suite (`tests/run-tests.sh`) |

> Exact command names come from `install.sh` / `bin/`. If a `cmas-*` shortcut is
> not on your `PATH`, call the matching `scripts/*.sh` directly — the docs list
> both forms.

## Verifying / testing

```bash
sudo tests/run-tests.sh            # full suite: layout + config + srsRAN + hackrf + runtime
tests/run-tests.sh --static        # config/layout checks only (no radio, safe anywhere)
tests/run-tests.sh --runtime       # only the "is it actually transmitting" checks
```

See [`../tests/README.md`](../tests/README.md) for details.
