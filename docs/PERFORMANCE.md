# Performance

Measured by the VM boot test (`.github/workflows/vm-boot.yml`) in Hyper-V virtual machines on
GitHub's runners: Windows 10 Pro 22H2 (build 19045.3803), 64 GB virtual disk, five minutes after a
restart with one user signed in. "Unchanged" is the same Windows media installed without KRB.
"Used memory" is total minus available memory. Physical computers will give different numbers.

## 22 December 2026, after the new artwork (run 51263508423)

| | KRB Lite, 4 GB, UEFI | Unchanged, 4 GB, UEFI | KRB Standard, 8 GB, BIOS |
|---|---|---|---|
| Used memory, MB | 1512 | 1546 | 1568 |
| Committed memory, MB | 1277 | 1397 | 1383 |
| Processes | 110 | 126 | 116 |
| Threads | 975 | 1132 | 1020 |
| Handles | 34758 | 41019 | 36579 |
| Running services | 89 | 94 | 91 |
| Startup entries | 3 | 4 | 3 |
| CPU, % | 3.1 | 2.8 | 2.8 |
| Boot, seconds | 28.6 | 29.8 | 30.3 |

## 22 December 2026, before the new artwork (run 51113867600)

| | KRB Lite, 4 GB, UEFI | Unchanged, 4 GB, UEFI | KRB Lite, 4 GB, BIOS |
|---|---|---|---|
| Used memory, MB | 1515 | 1626 | 1499 |
| Committed memory, MB | 1273 | 1484 | 1268 |
| Processes | 110 | 126 | 110 |
| Threads | 977 | 1136 | 979 |
| Handles | 34788 | 41151 | 34818 |
| Running services | 89 | 94 | 89 |
| Startup entries | 3 | 4 | 3 |
| CPU, % | 2.6 | 2.6 | 2.0 |
| Boot, seconds | 28.5 | 30.4 | 24.9 |

## What the numbers show

- At 4 GB, KRB Lite used about 1.5 GB after a restart, leaving about 2.5 GB available.
- Compared with unchanged Windows, KRB Lite ran 16 fewer processes, about 155 fewer threads and
  about 6,000 fewer handles in both runs, and committed 120 to 210 MB less memory.
- The used-memory saving was 34 MB in one run and 111 MB in the other, so expect a small gain that
  varies.
- CPU use at rest and boot time show no meaningful difference.
- The 8 GB Standard column cannot be compared with the 4 GB columns.

`krb measure -Label before` and `krb measure -Label after` record the same figures on your PC.
