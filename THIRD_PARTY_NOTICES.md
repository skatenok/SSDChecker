# Third-Party Notices

SSD Checker is an independent project and is not affiliated with, sponsored by
or endorsed by VLO, SSD/controller/NAND manufacturers, or the projects listed
below. Product and company names are trademarks or registered trademarks of
their respective owners.

## VLO

Vendor-specific command sequences and part of the NAND decoding tables were
studied using VLO's tools (<http://vlo.name:3000/ssdtool/>), including
`sf_info`, `sf_flash_id` and `smi_flash_id_ata`. No VLO binaries or source code
are included in this repository.

## ssd-flash-id

NAND decoding tables and parts of the Flash ID protocols were ported from
**ssd-flash-id** (<https://github.com/pseudolabel/ssd-flash-id>), which is
based on VLO's research. The project is distributed under the MIT License:

```text
MIT License

Copyright (c) 2026

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## psychite

Phison S11 VUC command information and part of the system information handling
are based on **psychite** (<https://github.com/trulycrisp/psychite>),
Copyright (c) trulycrisp, distributed under the MIT License. No psychite source
code is included in this repository.

## Specifications

NVMe and ATA/SAT command and data structure definitions follow the public
NVM Express and INCITS ATA specifications.
