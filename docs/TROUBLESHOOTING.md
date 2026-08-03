# Troubleshooting

Work top-down: confirm the **install/config** is sane, then the **cell comes
up**, then **SIB12 is scheduled**, then the **handset shows the alert**.

Fast triage:

```bash
sudo tests/run-tests.sh        # static config + runtime checks (a.k.a. cmas4g-test)
cmas4g-verify                    # is the cell up and broadcasting SIB12?
tail -n 50 /tmp/cmas_enb.log   # eNB RF/PHY (stdout)
tail -n 50 /tmp/cmas_epc.log   # core / S1 (stdout)
```

Default log locations: `/tmp/cmas_enb.log` (eNB stdout), `/tmp/enb.log` (eNB
file log), `/tmp/cmas_epc.log` (EPC stdout), `/tmp/epc.log` (EPC file log),
`/tmp/cmas_hackrf.log` (HackRF TX stage), `/tmp/enb_mac.pcap` (MAC PCAP).

---

## Install / config

**`cmas4g-*` command not found.** The installer links shortcuts into
`/usr/local/bin`. If missing, run `sudo ./install.sh`, or call the underlying
`scripts/*.sh` directly. Confirm `/usr/local/bin` is on your `PATH`.

**`tests/run-tests.sh` reports missing config.** A required file under `config/`
is absent. Re-run the installer; verify `config/enb_usrp.conf`,
`config/enb_hackrf.conf`, `config/epc.conf`, `config/sib.conf`, `config/rr.conf`,
`config/rb.conf`, and `config/user_db.csv.example` all exist.

**Wrong PLMN / IMSI.** PLMN must be `001-01` (`mcc = 001`, `mnc = 01`) in the eNB
and EPC configs, and the matching IMSI must be present in the stock srsRAN
database `/etc/srsran/user_db.csv`. The test suite checks the PLMN agreement and
warns if no matching IMSI is found.

---

## srsRAN binaries

**`srsenb` / `srsepc` not found.** This add-on does not build srsRAN — it uses
the system install at `/usr/local/bin/srsenb` and `/usr/local/bin/srsepc`
(v23.4.0). Confirm with `srsenb --version`. Do **not** rebuild or replace them.

**`error while loading shared libraries: libsrsran_*`.** Run `sudo ldconfig`. The
libraries live under `/usr/local/lib`; the add-on must not modify them.

---

## Cell does not come up (USRP)

**`No UHD device found` / `USRP not detected`.** `uhd_find_devices` should list a
B200/B210. Use a USB 3 port and cable; re-seat; check `dmesg | tail`. On first
use UHD loads the FPGA image (provided by `uhd_images_downloader`).

**eNB exits immediately.** Read `/tmp/cmas_enb.log`. Common causes: device busy
(another process holds the B210 — `pkill -x srsenb`), unsupported
`master_clock_rate`, or a config syntax error in `config/enb_usrp.conf`.

**`Invalid PRACH configuration` in `/tmp/cmas_enb.log`.** `config/sib.conf`'s
`prach_freq_offset` must satisfy both RF profiles, and the valid range depends
on `n_prb`:

- `prach_freq_offset = 0` is **fatal** on the USRP profile (`n_prb = 50`):
  "collides with PUCCH" → srsENB exits.
- On the HackRF/ZMQ profile (`n_prb = 6`) srsENB logs "prach=(4, 10) does not
  fit into the eNB PRBs=(0, 6)" but **continues to start**; CMAS/SIB12
  broadcast is unaffected (idle-mode SIB reception needs no PRACH).

Keep `prach_freq_offset = 4` — it is the only value that lets **both** profiles
come up. Do not "fix" it to 0 as the 6-PRB log line suggests; that breaks the
USRP profile.

**Underruns (`U`, `late`).** CPU starvation. Set the governor to `performance`
(`sudo cpupower frequency-set -g performance` or the DragonOS CPU gadget),
close other SDR tools, reduce `n_prb`.

---

## Cell does not come up (HackRF / ZMQ)

**Bridge prints `timeout, waiting for srsENB`.** srsENB is not running with the
ZMQ profile or not bound to port 2000. Check `ss -tlnp | grep 2000` and that
srsENB was started with `config/enb_hackrf.conf` (`device_name = zmq`,
`device_args` containing `tx_port=tcp://127.0.0.1:2000`).

**Only ~3 frames flow, then reply timeouts.** The eNB config sets an un-served
`rx_port` (e.g. an old `enb_hackrf.conf` with `rx_port=tcp://127.0.0.1:2001`):
the eNB PHY blocks waiting for uplink samples and stops serving the downlink.
The shipped TX-only profile sets **no `rx_port`** — re-copy/compare against
`config/enb_hackrf.conf`. If you must keep `rx_port` (custom setup), run
`hackrf/zmq_null_rx.py` to answer the uplink with zeros. Details:
[`HACKRF_CAPTURE.md`](HACKRF_CAPTURE.md) §3.

**`HackRF not detected` (`hackrf_info` fails).** `lsusb | grep HackRF`; run as
root or add your user to `plugdev`; re-seat USB.

**Garbled cell / phone can't read it.** `base_srate` in the eNB `device_args`
**must equal** the HackRF `-s` (both `11.52e6` by default). Mismatch = wrong
on-air bandwidth.

**`hackrf_transfer` underflow `U`.** CPU can't fill the pipe; lower `n_prb`/sample
rate or other load. For clipping, lower `--gain` or use `--fixed-scale 0.4`.

See also [`../hackrf/README.md`](../hackrf/README.md).

---

## Cell is up but no S1 / no core

**EPC has no `S1 Setup Response`.** The eNB and EPC must agree on MME/GTP
addresses and PLMN. Check `/tmp/epc.log` and the `mme_addr` / `gtp_bind_addr` in
the eNB config. Restart EPC before eNB (`cmas4g-start` does this order).

**`srs_spgw_sgi` tun errors.** The start script creates the SPGW tun interface
and enables `ip_forward`; this needs root. Run start commands with `sudo`.

---

## Cell is up but the handset shows no alert

This is almost always a **SIB12 scheduling** problem, not RF.

1. **SIB12 not scheduled.** `config/sib.conf`'s `sib1` must list `12` in
   `si_mapping_info` (`si_mapping_info = [ 12 ]`). A `sib12` block alone is not
   enough. See [`CMAS_SIB12.md`](CMAS_SIB12.md).
2. **Handset already showed it.** Phones de-duplicate by `(message_id,
   serial_num)`. Bump `serial_num` in `config/sib.conf` (e.g. `0x0C00` →
   `0x0C01`) and restart srsENB.
3. **Message id is not Presidential.** Non-`0x1112` classes can be disabled in
   the handset's alert settings; use `0x1112` for reliable display.
4. **Message too long.** Keep `warning_message` ≤ 93 chars (single segment).
5. **Phone didn't camp.** Confirm it selected PLMN `001-01` and the band you are
   transmitting (manual network/band selection helps; some iPhones need LTE mode
   forced). Lower `tx_gain` if the front end is overdriven.
6. **Phone caches SIBs.** Toggle airplane mode or reboot the handset to force a
   fresh SI acquisition.

Confirm SIB12 is actually transmitted by opening `/tmp/enb_mac.pcap` in
Wireshark and finding the BCCH SI message that carries SIB12.

---

## When all else fails

```bash
sudo cmas4g-stop                 # clean stop
pkill -9 -x srsenb srsepc      # force, if anything is stuck
pkill -x hackrf_transfer       # HackRF path
sudo tests/run-tests.sh --static   # re-validate config offline
```

Then restart from [`QUICKSTART.md`](QUICKSTART.md). For deeper internals see
[`AI_CONTEXT.md`](AI_CONTEXT.md).
