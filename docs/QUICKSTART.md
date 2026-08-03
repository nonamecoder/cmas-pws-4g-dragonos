# Quick start

Goal: broadcast `WIRELESS EMERGENCY ALERT - DRAGONOS` (CMAS message id
`0x1112`) on a test LTE cell (PLMN `001-01`) and see it on a test handset.

> **Before you transmit:** read [`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md).
> Transmit only inside a Faraday cage with minimum gain. This is illegal to do
> over the open air.

All commands assume the project lives at `/usr/src/cmas-pws-4g-dragonos`.

---

## 0. Install (once)

```bash
cd /usr/src/cmas-pws-4g-dragonos
sudo ./install.sh
```

The installer links the `cmas4g-*` shortcuts into `/usr/local/bin` and runs the
static self-tests. Configs stay in the project's `config/` directory (passed
explicitly to srsENB/srsEPC). It **does not** rebuild srsRAN — it uses the
existing `/usr/local/bin/srsenb` and `/usr/local/bin/srsepc`.

Validate before going on the air:

```bash
sudo tests/run-tests.sh            # equivalently: cmas4g-test
```

You want the layout/config/srsRAN checks green. The "runtime" checks are
expected to be skipped until the cell is running.

---

## 0.5 First run — no hardware, no RF

Everything below works with **no SDR attached and nothing on the air**:

```bash
# Static checks only (no root, no radio):
tests/run-tests.sh --static

# Software end-to-end on the ZMQ virtual radio (root + srsRAN binaries):
# brings up a real srsEPC+srsENB cell on the ZMQ profile, captures I/Q,
# decodes SIB1 offline and verifies the PLMN inside it.
sudo tests/run-tests.sh --verify   # equivalently: sudo tests/zmq_verify_4g.sh

# A replayable I/Q capture without any HackRF: menu option 12 records
# /tmp/cmas4g_capture_Ns.bin from the ZMQ cell.
sudo cmas4g-menu                   # -> 12) Capture to .bin file
```

The ZMQ radio keeps all samples on localhost, so none of this is a
transmission. When you are ready for real RF, every start path asks you to
type `YES` first (see the confirmation gate below).

---

## 1. USRP B210 path (default test path)

USRP B210 transmits the cell directly via UHD on **EARFCN 650 (DL 1935 MHz,
Band 2)**.

```bash
# Plug the B210 into a USB 3 port; confirm it is seen:
uhd_find_devices                  # should list a B200/B210

# Start core + cell with the CMAS SIB12 config:
sudo cmas4g-start                   # asks you to type YES before transmitting
                                    # (bypass for scripts: -y or CMAS_ASSUME_CAGE=1)

# In another terminal, audit config + process state:
cmas4g-verify                       # exits non-zero if a critical check fails
tail -f /tmp/cmas_enb.log         # watch eNB activity
```

Using an external 10 MHz reference or GPSDO? Pick the clock via the menu
(option 8 → Clock source), `CMAS_CLOCK=gpsdo sudo -E cmas4g-start`, or a
`clock_source=` token in `config/enb_usrp.conf` `device_args`.

Power on a CMAS-capable handset (in the cage), let it camp on `001-01`, and the
alert should pop within a modification period or two.

Stop:

```bash
sudo cmas4g-stop                    # or: scripts/stop_all.sh
```

Details and tuning: [`USRP_B210_GUIDE.md`](USRP_B210_GUIDE.md).

---

## 2. HackRF path (ZMQ bridge)

Here srsENB runs against a **ZMQ virtual radio**; a bridge converts that I/Q to
HackRF and `hackrf_transfer` puts it on the air. The carrier frequency is set on
the `hackrf_transfer` command line.

```bash
# One command brings up the whole HackRF path: srsEPC + srsENB with the
# HackRF/ZMQ eNB config (tx_port tcp://127.0.0.1:2000, base_srate 11.52e6)
# plus the bridge into hackrf_transfer:
sudo cmas4g-start hackrf

# (hackrf/hackrf_tx.sh alone drives ONLY the HackRF side — use it when srsENB
# is already running, or to re-attach the TX stage:)
sudo hackrf/hackrf_tx.sh          # wires zmq_to_hackrf_pipe.py | hackrf_transfer

# or run the bridge by hand once srsENB (ZMQ) is up:
python3 hackrf/zmq_to_hackrf_pipe.py --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \
    | hackrf_transfer -t - -f 1935000000 -s 11520000 -x 47 -a 1
```

The HackRF `-s` sample rate **must equal** the eNB `base_srate` (`11.52e6`).
Pick `-f` to match the band you configured. Details and gotchas:
[`HACKRF_GUIDE.md`](HACKRF_GUIDE.md).

To **record** the transmission to a `.bin` file you can replay later with
`hackrf_transfer` (no srsENB needed at replay time), see
[`HACKRF_CAPTURE.md`](HACKRF_CAPTURE.md).

---

## 3. Change the alert message or band

```bash
# Change the broadcast text (rewrites warning_message in config/sib.conf):
sudo scripts/update_alert.sh "CIVIL EMERGENCY: evacuate the test area now."
sudo cmas4g-stop && sudo cmas4g-start     # restart to apply

# Switch USRP band / EARFCN (presets: 2 3 4 5 7 12 13 28 66, or 'earfcn <N>'):
sudo config/switch_band.sh            # interactive, or pass a band argument
```

Message id stays `0x1112` (Presidential) unless you change `message_id` in
`config/sib.conf`. See [`CMAS_SIB12.md`](CMAS_SIB12.md) for the message-id table
and the 93-character single-segment limit.

---

## 4. Use the menu instead

```bash
cmas4g-menu
```

The interactive menu wraps all of the above with live status: start/stop,
change alert message and type, serial numbers, band/EARFCN (presets include
bands 3 and 28), PLMN, RF backend and clock source (USRP/HackRF,
internal/external/gpsdo), logs, self-tests, verify, and a hardware-less .bin
capture (option 12). Both `cmas4g-menu` (4G) and `cmas5g-menu` (5G) share the
same layout and option numbering.

---

## If something is wrong

```bash
tests/run-tests.sh                # what's misconfigured?
cmas4g-verify                     # config/process audit (exit code tells you)
```

Then see [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md).
