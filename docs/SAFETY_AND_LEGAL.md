# Safety and legal — READ BEFORE TRANSMITTING

This tool operates an LTE base station that broadcasts an **emergency alert
(CMAS / Public Warning System)** to nearby phones. Treat it as live, dangerous
RF equipment with legal consequences, not a software demo.

## The one rule

> **Never transmit over the open air. Operate only inside a Faraday cage / fully
> RF-shielded enclosure, at the minimum gain needed to reach the test handset
> inside it.**

If a phone you do not own could possibly receive this signal, you are doing it
wrong. A Presidential Alert (`0x1112`) cannot be dismissed or disabled by the
recipient — broadcasting one to the public causes real panic and is a crime.

## Why this is sensitive

- **PWS/CMAS is unauthenticated.** Handsets accept warning messages from any cell
  they camp on, with no integrity or origin check. That is the entire point of
  the research (arXiv:2207.02506) — and why an unshielded test is an attack on
  everyone in range.
- **Presidential alerts are non-maskable.** Message id `0x1112` overrides user
  alert settings on essentially all phones.
- **You are running a rogue cell.** srsENB advertises a PLMN and can attract real
  handsets that try to camp, disrupting their normal service.

## Legal

Transmitting on licensed cellular spectrum without authorization is illegal in
virtually every country (in the US: FCC violations, and broadcasting false
emergency alerts carries additional federal penalties). Causing a phone to
display a false emergency alert can be a serious criminal offense independent of
the spectrum issue.

This project is provided **for authorized security research and education only.**
You are solely responsible for operating it lawfully. Use it only:

- inside a Faraday cage / shielded room with no leakage,
- on **test PLMNs only** — this box uses `001-01`,
- with **test SIMs / test handsets you own** (test IMSI `001010123456789`),
- under any authorization your jurisdiction and institution require.

## Operating checklist

Before you start a transmission:

- [ ] USRP/HackRF antenna and the test handset are **inside a sealed Faraday
      cage**; the lid is closed.
- [ ] No production SIMs and no third-party phones are in or near the cage.
- [ ] PLMN is a test PLMN (`001-01`); you did **not** change it to a real
      operator's MCC/MNC.
- [ ] `tx_gain` (USRP) / `--gain` (HackRF) is as **low** as works — start low and
      raise only if the handset won't camp; add attenuators if available.
- [ ] You are authorized to run this in this location.
- [ ] You can stop instantly: `sudo cmas-stop` (and `pkill -x hackrf_transfer`
      for the HackRF path).

After the test:

- [ ] Stop all transmission (`cmas-stop`); confirm `srsenb`/`srsepc` are gone.
- [ ] Power down / disconnect the SDR.

## What this add-on deliberately does NOT do

- It does not rebuild or modify the system srsRAN, its binaries, libraries, or
  the `/etc/srsran/` defaults — it only adds its own configs and scripts.
- It defaults to a **test PLMN** and a clearly-labeled test message
  (`Message from your supreme leader. Trust me. tinyurl.com/yc56djp8`), not a realistic spoof.

Keep it that way. If you change the PLMN to a real operator or remove the "test"
labeling, you have crossed from research into an attack on the public.
