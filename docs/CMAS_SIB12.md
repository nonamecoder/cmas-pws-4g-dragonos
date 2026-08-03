# CMAS / SIB12 — how the broadcast works

This page explains what the add-on actually puts on the air and how to change
it. CMAS (Commercial Mobile Alert System, the US name for the 3GPP Public
Warning System / PWS) alerts are carried in LTE by **SIB12** (System Information
Block Type 12). ETWS primary/secondary notifications use SIB10/SIB11; this
add-on focuses on the CMAS path (SIB12).

## Why this works at all (no authentication)

PWS broadcast messages are **not authenticated or integrity protected**. Any
cell a handset camps on can deliver a warning, and Presidential-level alerts
(message id `0x1112`) cannot be disabled by the user. That is the vulnerability
demonstrated here (arXiv:2207.02506). It is also why this must only ever run
inside a Faraday cage — see [`SAFETY_AND_LEGAL.md`](SAFETY_AND_LEGAL.md).

## How srsENB broadcasts it

The system `srsenb` on this box (v23.4.0) supports SIB12 directly — it has a
`parse_sib12` config parser and understands the `message_id`, `serial_num`,
`data_coding_scheme`, and `warning_message` fields. No srsRAN rebuild or patch
is required; the add-on only supplies config.

Two things must both be true in `config/sib.conf`:

1. **A `sib12` block** defines the warning.
2. **`sib1` schedules SIB12** by listing index `12` in `si_mapping_info`.

If the `sib12` block exists but SIB12 is not scheduled in `sib1`, the message is
never transmitted (this is the most common "cell is up but no alert" cause).

### `config/sib.conf` — the relevant parts

```ini
sib1 =
{
    intra_freq_reselection = "Allowed";
    q_rx_lev_min = -65;
    cell_barred  = "NotBarred";
    si_window_length = 20;
    sched_info =
    (
        {
            si_periodicity  = 16;          # SI period in radio frames
            si_mapping_info = [ 12 ];      # <-- schedule SIB12 (REQUIRED)
        }
    );
    system_info_value_tag = 0;
};

# ... sib2 / sib3 ...

sib12 =
{
    message_id        = 0x1112;            # Presidential Alert (cannot be silenced)
    serial_num        = 0x0C00;            # bump to force handsets to re-show
    data_coding_scheme = 0x01;             # 0x01 = GSM 7-bit default, English
    warning_message   = "WIRELESS EMERGENCY ALERT - DRAGONOS";
};
```

> Field name is `warning_message` (not `warning_msg`) for this srsENB build.

## Message id reference (CMAS)

| `message_id` | Alert class                         | User-disableable? |
|-------------:|-------------------------------------|-------------------|
| `0x1112`     | Presidential Alert                  | No                |
| `0x1113`     | Extreme Threat                      | Yes               |
| `0x1114`     | Severe Threat                       | Yes               |
| `0x1115`     | AMBER Alert                         | Yes               |
| `0x1116`     | Required Monthly Test (RMT)         | Yes (test)        |
| `0x1117`     | CMAS Exercise                       | Yes (test)        |

The project default is `0x1112` so the alert reliably displays on a test handset.

## `serial_num` and de-duplication

Handsets de-duplicate a warning by `(message_id, serial_num)`. If you re-send the
same pair, a phone that already showed it may ignore the repeat. To force a fresh
alert without changing the text, **increment `serial_num`** (e.g. `0x0C00` →
`0x0C01`) and restart srsENB.

The serial number also encodes a *geographical scope* and *message code* per
3GPP; for test purposes any changing value works.

The add-on's helpers (`scripts/cmas_common.sh`) auto-increment the serial on
every start so you never have to hand-edit it. Each alert type owns a base
spaced `0x400` apart — Presidential `0x0C00`, Extreme `0x1000`, Severe
`0x1400`, AMBER `0x1800`, RMT `0x1C00`, Exercise `0x2000`, Operator `0x2400` —
and the low 10 bits are the TS 23.041 update number, incremented per broadcast
and wrapping 1023 → 0 (1024 distinct serials per type before any reuse).

## `data_coding_scheme`

`0x01` selects the GSM 7-bit default alphabet (English). srsENB handles the GSM
7-bit packing of `warning_message` for you — you write plain ASCII text. Other
DCS values select different alphabets (e.g. UCS-2); stick with `0x01` unless you
specifically need non-Latin text.

## Length limit

A single SIB12 segment holds at most **93 characters** of GSM 7-bit text. Keep
`warning_message` ≤ 93 chars. Longer messages require multi-segment SIB12, which
this add-on does not configure by default. The test suite flags a too-long
message.

## Changing the message

```bash
# Helper (rewrites warning_message in config/sib.conf):
sudo scripts/update_alert.sh "CIVIL EMERGENCY: this is only a test."

# or edit config/sib.conf by hand, then restart:
sudo cmas4g-stop && sudo cmas4g-start
```

Changes take effect only after srsENB restarts (SIB content is read at startup).

## Confirming it is on the air

- `cmas4g-verify` / `scripts/verify_cmas.sh` — checks processes, S1, and that SIB12 is
  scheduled/configured.
- `tests/run-tests.sh` — static validation of the `sib12` block and scheduling.
- Wireshark on `/tmp/enb_mac.pcap` — look for the BCCH SI message carrying
  SIB12.
- A second SDR running an LTE cell scanner, or the target handset itself showing
  the alert.

## Relationship to the RF paths

SIB12 content is identical regardless of front end. The **USRP B210** path
([`USRP_B210_GUIDE.md`](USRP_B210_GUIDE.md)) transmits it directly on EARFCN
650; the **HackRF** path ([`HACKRF_GUIDE.md`](HACKRF_GUIDE.md)) carries the same
srsENB output over ZMQ to the HackRF. You configure the warning once in
`config/sib.conf`.
