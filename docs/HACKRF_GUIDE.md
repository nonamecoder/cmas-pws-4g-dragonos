# HackRF guide

The HackRF One has no native srsRAN RF driver, so this path runs srsENB against
a **ZeroMQ virtual radio** and bridges that I/Q to the HackRF:

```
srsENB (ZMQ tx_port :2000) -> zmq_to_hackrf_pipe.py -> hackrf_transfer -t - -> air
        complex64 @ base_srate        int8 I/Q                 USB
```

The HackRF sets the **on-air frequency** (`hackrf_transfer -f`); srsENB only
produces baseband, so `dl_earfcn`/`tx_gain` in the eNB config do **not** set the
transmit frequency in this mode.

> The deep reference (full flag table, integration contract, internals) lives in
> [`../hackrf/README.md`](../hackrf/README.md). This page is the operator
> walkthrough. Read [`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md) first.

## Defaults (this box)

| Parameter            | Value                                          |
|----------------------|------------------------------------------------|
| ZMQ tx_port          | `tcp://127.0.0.1:2000`                          |
| Sample rate          | `11.52e6` → `hackrf_transfer -s 11520000`       |
| Bandwidth            | **10 MHz LTE** (`n_prb = 50`)                    |
| Frequency            | EARFCN `822` → 1952.2 MHz (Band 2), set on HackRF |
| TX VGA gain          | `47` dB (`-x`), RF amp on (`-a 1`)              |
| CMAS message / id    | `WIRELESS EMERGENCY ALERT - DRAGONOS` / `0x1112` |

The sample rate is the contract: **`base_srate` in the eNB `[rf] device_args`
MUST equal the HackRF `-s`**. Both default to `11.52e6`. A mismatch yields the
wrong on-air bandwidth and an unreadable cell.

## 1. Preflight

```bash
hackrf/hackrf_check.sh        # checks HackRF, python deps, srsenb, ZMQ port
hackrf_info                   # should print the HackRF serial/board id
pip3 install -r hackrf/requirements.txt   # pyzmq + numpy (once)
```

## 2. Start the cell on the ZMQ profile (menu recommended)

The easiest way to transmit with the HackRF is through the menu:

```bash
sudo cmas4g-menu
```

Set the RF backend to **HackRF One** (option 8 → 1), then choose **Start
broadcast** (option 1). The menu will:

1. Capture 30 seconds of baseband I/Q into a `.bin` file, showing a live
   progress bar.
2. Start `hackrf_transfer` and loop that file on the air automatically.

The capture-and-loop approach is more reliable than the live ZMQ→HackRF pipe
because it avoids real-time underruns and clock drift.

For manual control, srsENB must run with the **ZMQ** eNB profile,
`config/enb_hackrf.conf`, whose `[rf]` section is:

```ini
[rf]
device_name = zmq
device_args = tx_port=tcp://127.0.0.1:2000,id=enb,base_srate=11.52e6
```

Start core + cell (the project's start command selects the HackRF profile):

```bash
sudo cmas4g-start hackrf            # or: sudo scripts/start_epc.sh && sudo CMAS_RF_MODE=hackrf scripts/start_enb.sh
```

CMAS content is unchanged from the USRP path — it is in `config/sib.conf`
(`sib12` block) and scheduled by `sib1` (`si_mapping_info = [ 12 ]`).

**ZMQ-only software mode:** if no HackRF is attached, `cmas4g-start hackrf`
keeps the cell up anyway — the HackRF TX stage is skipped with a warning and
srsEPC + srsENB stay running (exit 0, nothing radiates). This is the
supported way to run a pure software cell for tests and `.bin` captures:
`cmas4g-verify` reports it as "ZMQ-only software mode (no HackRF attached)"
instead of failing, and `tests/zmq_verify_4g.sh` / menu option 12 work
against it directly. A failed TX stage **with** a HackRF attached still
tears the cell down and exits 1.

## 3. Transmit with the HackRF

`hackrf_tx.sh` drives only the HackRF side and waits for the ZMQ port, so order
does not matter:

```bash
# defaults: EARFCN 650 (1935 MHz), 11.52 Msps, TX VGA 47 dB, amp on
sudo hackrf/hackrf_tx.sh

# explicit frequency or different band/gain
sudo hackrf/hackrf_tx.sh --freq 739000000        # Band 12
sudo hackrf/hackrf_tx.sh --earfcn 600 --gain 40  # Band 2, lower gain
```

Or wire the pipe yourself:

```bash
python3 hackrf/zmq_to_hackrf_pipe.py --port tcp://127.0.0.1:2000 --sample-rate 11.52e6 \
  | hackrf_transfer -t - -f 1935000000 -s 11520000 -x 47 -a 1
```

You should see the bridge report frames/samples flowing and `hackrf_transfer`
streaming without underruns (`U`).

## 4. Stop

```bash
sudo hackrf/hackrf_tx.sh    # Ctrl+C — cleans up its own bridge + hackrf_transfer
sudo cmas4g-stop              # stop srsENB + srsEPC
```

## Gotchas

- **`timeout, waiting for srsENB`** from the bridge: srsENB is not up or not
  bound to port 2000. Check `ss -tlnp | grep 2000` and `/tmp/cmas_enb.log`.
- **Underflow `U`** from `hackrf_transfer`: the CPU can't keep the pipe full —
  reduce `n_prb`/sample rate or other load; set the CPU governor to
  `performance`.
- **No cell at all**: make sure the antenna is on the HackRF **TX/RX** port,
  not the **RX** port. The RX port cannot transmit.
- **Garbled / no cell**: confirm `base_srate` == HackRF `-s` (both `11.52e6`),
  and that the handset supports the chosen band.
- **Clipping / too hot**: lower `--gain`; for a steadier OFDM envelope use
  `--fixed-scale` (e.g. `0.4`) instead of auto peak-normalisation.
- **Frequency**: the optional all-Python bridge `zmq_to_hackrf.py` defaults to
  1935 MHz (EARFCN 650) like everything else; pass `--freq <Hz>` if you changed
  bands. The recommended `hackrf_tx.sh` path derives the frequency from the
  EARFCN automatically.

## 5. Record the transmission (`.bin` capture)

The same bridge output that feeds `hackrf_transfer` can be tee'd/redirected to
an int8 I/Q `.bin` file for offline analysis or replay without srsENB. See
[`HACKRF_CAPTURE.md`](HACKRF_CAPTURE.md) for the full capture/replay workflow.

More: [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) and
[`../hackrf/README.md`](../hackrf/README.md).
