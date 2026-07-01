# cmas-pws-4g-dragonos

Portable **CMAS / ETWS (Public Warning System) broadcast add-on** for DragonOS,
built on top of the **already-installed system srsRAN 4G** (v23.4.0, ZeroMQ
enabled). It broadcasts a 4G/LTE cell that carries a **SIB12 CMAS warning
message** so a CMAS-capable test handset shows an emergency alert.

This add-on **reuses** the existing srsRAN install. It does **not** rebuild or
modify srsRAN:

- It runs `/usr/local/bin/srsenb` and `/usr/local/bin/srsepc` as-is.
- It keeps its own configs under `config/` and never edits the
  `/etc/srsran/*` defaults or `/usr/src/srsRAN_4G/`.

> **AUTHORIZED SECURITY RESEARCH ONLY.** Transmitting a cellular signal over the
> air without authorization is illegal in essentially every jurisdiction. Run
> only inside a Faraday cage / RF-shielded enclosure with attenuated, low-gain
> output. See [`docs/SAFETY_AND_LEGAL.md`](docs/SAFETY_AND_LEGAL.md).

## What it does

```
                          +-------------------+
  CMAS message  ---->     |   srsENB (SIB12)  |  encodes a real 3GPP SIB12
  (config/sib.conf)       |   + srsEPC core   |  warning message, broadcasts it
                          +---------+---------+
                                    |
            +-----------------------+------------------------+
            |                                                |
      USRP B210 path                                   HackRF path
   (direct UHD, EARFCN 650)                  (srsENB ZMQ -> bridge -> HackRF)
   DL 1935 MHz / Band 2                        tcp://127.0.0.1:2000, 11.52 MHz
            |                                                |
            +--------------------> over the air <------------+
                                    (Faraday cage)
                                         |
                               CMAS-capable handset
                            shows "Message from your supreme leader. Trust me. tinyurl.com/yc56djp8"
```

## Default test parameters (this DragonOS box)

| Parameter            | Value                                       |
|----------------------|---------------------------------------------|
| PLMN                 | `001-01` (MCC `001`, MNC `01`) — test PLMN  |
| Test IMSI            | `001010123456789` (in `config/user_db.csv`) |
| USRP B210 band       | EARFCN `650` → DL 1935 MHz, Band 2 FDD     |
| HackRF ZMQ tx_port   | `tcp://127.0.0.1:2000`                       |
| HackRF base_srate    | `11.52e6` (= `hackrf_transfer -s 11520000`) |
| CMAS message         | `Message from your supreme leader. Trust me. tinyurl.com/yc56djp8`                                       |
| CMAS message id      | `0x1112` (Presidential — cannot be silenced)|

## Layout

| Path          | Purpose                                                          |
|---------------|------------------------------------------------------------------|
| `bin/`        | `cmas-*` command shortcuts installed to `/usr/local/bin`         |
| `config/`     | srsRAN configs: `enb*.conf`, `epc.conf`, `sib.conf`, `rr.conf`, `rb.conf`, `user_db.csv`, band switching |
| `hackrf/`     | ZMQ→HackRF bridge (`zmq_to_hackrf_pipe.py`) and HackRF scripts   |
| `scripts/`    | start / stop / verify / update helper scripts                    |
| `docs/`       | guides (start here: [`docs/README.md`](docs/README.md))          |
| `tests/`      | install / config / runtime self-tests (`tests/run-tests.sh`)     |
| `install.sh`  | installer — copies configs, links `cmas-*` commands              |
| `cmas-menu`   | interactive control menu                                         |

## Quick start

```bash
# 1. Install (links cmas-* commands, does NOT rebuild srsRAN)
sudo ./install.sh

# 2. Validate the install and config
sudo tests/run-tests.sh          # or: cmas-test

# 3. Bring up the cell (USRP B210 path) and broadcast the alert
sudo cmas-start                  # starts srsEPC + srsENB with SIB12
cmas-verify                      # confirm SIB12/CMAS is on the air

# 4. Stop everything
sudo cmas-stop
```

See [`docs/QUICKSTART.md`](docs/QUICKSTART.md) for the HackRF path and the
step-by-step walkthrough.

## Documentation

- [`docs/README.md`](docs/README.md) — documentation index
- [`docs/QUICKSTART.md`](docs/QUICKSTART.md) — fastest path for USRP and HackRF
- [`docs/USRP_B210_GUIDE.md`](docs/USRP_B210_GUIDE.md) — USRP B210 specifics
- [`docs/HACKRF_GUIDE.md`](docs/HACKRF_GUIDE.md) — HackRF + ZMQ bridge
- [`docs/CMAS_SIB12.md`](docs/CMAS_SIB12.md) — how the CMAS/SIB12 broadcast works
- [`docs/TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md) — common failures and fixes
- [`docs/SAFETY_AND_LEGAL.md`](docs/SAFETY_AND_LEGAL.md) — **read before transmitting**
- [`docs/AI_CONTEXT.md`](docs/AI_CONTEXT.md) — technical spec for maintainers / agents

## Research basis

Demonstrates the unauthenticated nature of the LTE/5G Public Warning System, per
*"On the Security of the Public Warning System in 5G Networks"*, Bitsikas et al.,
arXiv:2207.02506 (2022).
