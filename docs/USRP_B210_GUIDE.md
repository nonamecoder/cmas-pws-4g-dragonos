# USRP B210 guide

The USRP B210 is the default RF front end on this DragonOS box. srsENB drives it
directly over UHD — there is no ZMQ bridge in this path.

> Read [`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md) first. Faraday cage,
> minimum gain, test PLMN only.

## Carrier

| Parameter      | Value                                   |
|----------------|-----------------------------------------|
| EARFCN (DL)    | `650`                                   |
| DL frequency   | 1935.0 MHz                              |
| UL EARFCN      | `18650`                                 |
| UL frequency   | 1855.0 MHz                             |
| Band           | 2 (FDD)                                 |
| Default BW     | set in `config/enb_usrp.conf` (`n_prb`) |

EARFCN→frequency for Band 2: `DL = 1930 + 0.1·(EARFCN − 600)` MHz, so
`650 → 1935.0` MHz.

## 1. Confirm the device

```bash
uhd_find_devices            # should print a B200/B210 with a serial
uhd_usrp_probe 2>/dev/null | head -40   # optional, fuller probe
```

If the B210 is not found:

- Use a **USB 3.0** port and cable (blue port). USB 2 starves the B210.
- Re-seat the device; check `dmesg | tail` for enumeration.
- If you just plugged it in, the FPGA image may need loading; UHD does this
  automatically on first use (`uhd_images_downloader` provides the images).

## 2. Configuration

The USRP eNB config is `config/enb_usrp.conf`. Relevant fields:

```ini
[enb]
mcc = 001
mnc = 01

[rf]
dl_earfcn  = 650
tx_gain    = 80            # start LOW; raise only as needed inside the cage
                           # (B210 maximum is 89.8 dB)
rx_gain    = 60
# device_name not set -> "auto" (UHD is picked up automatically)
device_args = type=b200    # add ",serial=<your B210 serial>" to pin a unit
# clock source: append ",clock_source=external" (10 MHz ref) or
# ",clock_source=gpsdo" — or use menu option 8 / CMAS_CLOCK
```

CMAS content is **not** here — it lives in `config/sib.conf` (`sib12` block) and
is scheduled by `config/sib.conf`'s `sib1` (`si_mapping_info = [ 12 ]`). See
[`CMAS_SIB12.md`](CMAS_SIB12.md).

> `tx_gain` is the single biggest safety/quality knob. In a cage you usually
> need a **low** gain (often 50–70 dB) plus attenuators. Too high overdrives the
> handset front end and the phone may refuse to camp.

## 3. Run

```bash
sudo cmas4g-start                 # starts srsEPC then srsENB (USRP)
# under the hood: srsepc config/epc.conf  &  srsenb config/enb_usrp.conf

# logs
tail -f /tmp/cmas_enb.log       # eNB stdout (RF init, PHY)
tail -f /tmp/cmas_epc.log       # core / S1
```

Healthy startup shows UHD opening the B200, setting the TX/RX frequency near
1935/1855 MHz, and the EPC logging an **S1 Setup Response** once the eNB
connects.

## 4. Verify the broadcast

```bash
cmas4g-verify
```

Look for: both `srsenb` and `srsepc` running, S1 up, and SIB12 scheduled. To see
SIB12 on the air, decode with a second SDR/handset, or watch the eNB MAC PCAP
(`/tmp/enb_mac.pcap`) in Wireshark for the SI message carrying SIB12.

## 5. Switch band / EARFCN

```bash
sudo config/switch_band.sh
```

This rewrites the active EARFCN (and any band-dependent RF settings) in the eNB
config. Restart the cell afterward:

```bash
sudo cmas4g-stop && sudo cmas4g-start
```

Pick a band your test handset actually supports, and remember the carrier must
stay inside your shielded enclosure.

## Tuning notes

- **Phone won't camp:** lower `tx_gain`, verify the handset supports Band 2 (or
  switch to a band it does), and confirm PLMN `001-01` is selectable (manual
  network selection helps on some phones).
- **Underruns (`U` / late) in eNB log:** CPU starvation. Set the CPU governor to
  `performance` and close other SDR tools; reduce `n_prb` if it persists.
- **Alert never shows but cell is fine:** check `config/sib.conf` actually
  contains a `sib12` block *and* `sib1` schedules SIB12 — see
  [`CMAS_SIB12.md`](CMAS_SIB12.md) and [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md).
