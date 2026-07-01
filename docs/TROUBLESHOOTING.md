# Troubleshooting

Work top-down: confirm the **install/config** is sane, then the **cell comes
up**, then **SIB12 is scheduled**, then the **handset shows the alert**.

Fast triage:

```bash
sudo tests/run-tests.sh        # static config + runtime checks (a.k.a. cmas-test)
cmas-verify                    # is the cell up and broadcasting SIB12?
tail -n 50 /tmp/enb_stdout.log # eNB RF/PHY
tail -n 50 /tmp/epc.log        # core / S1
```

Default log locations: `/tmp/enb.log` (eNB file log), `/tmp/enb_stdout.log`
(eNB stdout), `/tmp/epc.log`, `/tmp/enb_mac.pcap` (MAC PCAP). The HackRF path may
also use `/tmp/hackrf_cmas.log` and `/tmp/bridge_cmas.log`.

---

## Install / config

**`cmas-*` command not found.** The installer links shortcuts into
`/usr/local/bin`. If missing, run `sudo ./install.sh`, or call the underlying
`scripts/*.sh` directly. Confirm `/usr/local/bin` is on your `PATH`.

**`tests/run-tests.sh` reports missing config.** A required file under `config/`
is absent. Re-run the installer; verify `config/enb_usrp.conf`,
`config/enb_hackrf.conf`, `config/epc.conf`, `config/sib.conf`, `config/rr.conf`,
`config/rb.conf`, `config/user_db.csv` all exist.

**Wrong PLMN / IMSI.** PLMN must be `001-01` (`mcc = 001`, `mnc = 01`) in the eNB
and EPC configs, and the test IMSI `001010123456789` must be present in
`config/user_db.csv`. The test suite checks all three.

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

**eNB exits immediately.** Read `/tmp/enb_stdout.log`. Common causes: device busy
(another process holds the B210 — `pkill -x srsenb`), unsupported
`master_clock_rate`, or a config syntax error in `config/enb_usrp.conf`.

**Underruns (`U`, `late`).** CPU starvation. Set the governor to `performance`,
close other SDR tools, reduce `n_prb`. `start_enb.sh` sets the governor where it
can.

---

## Cell does not come up (HackRF / ZMQ)

**Bridge prints `timeout, waiting for srsENB`.** srsENB is not running with the
ZMQ profile or not bound to port 2000. Check `ss -tlnp | grep 2000` and that
srsENB was started with `config/enb_hackrf.conf` (`device_name = zmq`,
`device_args` containing `tx_port=tcp://127.0.0.1:2000`).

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
the eNB config. Restart EPC before eNB (`cmas-start` does this order).

**`srs_spgw_sgi` tun errors.** The start script creates the SPGW tun interface
and enables `ip_forward`; this needs root. Run start commands with `sudo`.

---

## Cell is up but the handset shows no alert

This is almost always a **SIB12 scheduling** problem, not RF.

1. **SIB12 not scheduled.** `config/sib.conf`'s `sib1` must list `12` in
   `si_mapping_info` (`si_mapping_info = [ 12 ]`). A `sib12` block alone is not
   enough. See [`CMAS_SIB12.md`](CMAS_SIB12.md).
2. **Handset already showed it.** Phones de-duplicate by `(message_id,
   serial_num)`. Bump `serial_num` in `config/sib.conf` (e.g. `0x3001` →
   `0x3002`) and restart srsENB.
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
sudo cmas-stop                 # clean stop
pkill -9 -x srsenb srsepc      # force, if anything is stuck
pkill -x hackrf_transfer       # HackRF path
sudo tests/run-tests.sh --static   # re-validate config offline
```

Then restart from [`QUICKSTART.md`](QUICKSTART.md). For deeper internals see
[`AI_CONTEXT.md`](AI_CONTEXT.md).
