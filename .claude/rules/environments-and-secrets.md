## Environments

use local host to rundb unit tests
use MSSQL server: CTRL, Db: envionx to test data before appling on production
use MySQL server in container on : CTRL , Db: envmap to test data before appling on production

## Secrets
- `mssql/UNIT_TESTS/config.ini` contains **live SMTP credentials** under `[mail]`.
- `mysql/UNIT_TESTS/config.ini` contains **live SMTP credentials** under `[mail]`.
  Do **not** copy those values into other files, commits, or logs.
