# Quick start

Goal: broadcast `Message from your supreme leader. Trust me. tinyurl.com/yc56djp8` (CMAS message id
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

The installer copies `config/` into place and links the `cmas-*` shortcuts. It
**does not** rebuild srsRAN — it uses the existing `/usr/local/bin/srsenb` and
`/usr/local/bin/srsepc`.

Validate before going on the air:

```bash
sudo tests/run-tests.sh            # equivalently: cmas-test
```

You want the layout/config/srsRAN checks green. The "runtime" checks are
expected to be skipped until the cell is running.

---

## 1. USRP B210 path (default test path)

USRP B210 transmits the cell directly via UHD on **EARFCN 650 (DL 1935 MHz,
Band 2)**.

```bash
# Plug the B210 into a USB 3 port; confirm it is seen:
uhd_find_devices                  # should list a B200/B210

# Start core + cell with the CMAS SIB12 config:
sudo cmas-start                   # or: sudo scripts/start_enb.sh  (+ start_epc.sh)

# In another terminal, confirm SIB12/CMAS is live:
cmas-verify                       # or: scripts/verify.sh
tail -f /tmp/enb_stdout.log       # watch eNB activity
```

Power on a CMAS-capable handset (in the cage), let it camp on `001-01`, and the
alert should pop within a modification period or two.

Stop:

```bash
sudo cmas-stop                    # or: scripts/stop_all.sh
```

Details and tuning: [`USRP_B210_GUIDE.md`](USRP_B210_GUIDE.md).

---

## 2. HackRF path (ZMQ bridge)

Here srsENB runs against a **ZMQ virtual radio**; a bridge converts that I/Q to
HackRF and `hackrf_transfer` puts it on the air. The carrier frequency is set on
the `hackrf_transfer` command line.

```bash
# Start srsENB using the HackRF/ZMQ eNB config (tx_port tcp://127.0.0.1:2000,
# base_srate 11.52e6) plus the bridge into hackrf_transfer:
sudo hackrf/hackrf_tx.sh          # wires zmq_to_hackrf_pipe.py | hackrf_transfer

# or run the bridge by hand once srsENB (ZMQ) is up:
python3 hackrf/zmq_to_hackrf_pipe.py --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \
    | hackrf_transfer -t - -f 1935000000 -s 11520000 -x 47 -a 1
```

The HackRF `-s` sample rate **must equal** the eNB `base_srate` (`11.52e6`).
Pick `-f` to match the band you configured. Details and gotchas:
[`HACKRF_GUIDE.md`](HACKRF_GUIDE.md).

---

## 3. Change the alert message or band

```bash
# Change the broadcast text (rewrites warning_message in config/sib.conf):
sudo scripts/update_alert.sh "CIVIL EMERGENCY: evacuate the test area now."
sudo cmas-stop && sudo cmas-start     # restart to apply

# Switch USRP band / EARFCN:
sudo config/switch_band.sh            # interactive, or pass a band argument
```

Message id stays `0x1112` (Presidential) unless you change `message_id` in
`config/sib.conf`. See [`CMAS_SIB12.md`](CMAS_SIB12.md) for the message-id table
and the 93-character single-segment limit.

---

## 4. Use the menu instead

```bash
cmas-menu
```

The interactive menu wraps all of the above: start/stop, change message, switch
band, verify, view logs.

---

## If something is wrong

```bash
tests/run-tests.sh                # what's misconfigured?
cmas-verify                       # is the cell actually transmitting SIB12?
```

Then see [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md).
