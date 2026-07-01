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
| Frequency            | EARFCN `650` → 1935.0 MHz (Band 2), set on HackRF |
| TX VGA gain          | `47` dB (`-x`), RF amp on (`-a 1`)              |
| CMAS message / id    | `Message from your supreme leader. Trust me. tinyurl.com/yc56djp8` / `0x1112` |

The sample rate is the contract: **`base_srate` in the eNB `[rf] device_args`
MUST equal the HackRF `-s`**. Both default to `11.52e6`. A mismatch yields the
wrong on-air bandwidth and an unreadable cell.

## 1. Preflight

```bash
hackrf/hackrf_check.sh        # checks HackRF, python deps, srsenb, ZMQ port
hackrf_info                   # should print the HackRF serial/board id
pip3 install -r hackrf/requirements.txt   # pyzmq + numpy (once)
```

## 2. Start the cell on the ZMQ profile

srsENB must run with the **ZMQ** eNB profile, `config/enb_hackrf.conf`, whose
`[rf]` section is:

```ini
[rf]
device_name = zmq
device_args = tx_port=tcp://127.0.0.1:2000,base_srate=11.52e6
```

Start core + cell (the project's start command selects the HackRF profile):

```bash
sudo cmas-start --hackrf          # or scripts/start_enb.sh with the hackrf conf
```

CMAS content is unchanged from the USRP path — it is in `config/sib.conf`
(`sib12` block) and scheduled by `sib1` (`si_mapping_info = [ 12 ]`).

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
sudo cmas-stop              # stop srsENB + srsEPC
```

## Gotchas

- **`timeout, waiting for srsENB`** from the bridge: srsENB is not up or not
  bound to port 2000. Check `ss -tlnp | grep 2000` and `/tmp/enb_stdout.log`.
- **Underflow `U`** from `hackrf_transfer`: the CPU can't keep the pipe full —
  reduce `n_prb`/sample rate or other load; set the CPU governor to
  `performance`.
- **Garbled / no cell**: confirm `base_srate` == HackRF `-s` (both `11.52e6`),
  and that the handset supports the chosen band.
- **Clipping / too hot**: lower `--gain`; for a steadier OFDM envelope use
  `--fixed-scale` (e.g. `0.4`) instead of auto peak-normalisation.
- **Frequency**: the optional all-Python bridge `zmq_to_hackrf.py` has its own
  `--freq` default — always pass `--freq`/`--earfcn` explicitly there. The
  recommended `hackrf_tx.sh` path derives 1935 MHz from EARFCN 650 correctly.

More: [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) and
[`../hackrf/README.md`](../hackrf/README.md).
