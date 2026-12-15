## Important
- The database is distributed, meaning there are several nodes connected through peer-to-peer or 2-way replication
- In most cases, the primary key is a GUID v7.
- The business logic must take the distributed database schema into account.
- When create/modify existing function always mention what service/module/class/method calling it.
- No any direct call to database table. app can use ot view or function or procedure for insert/select/execute operations
- If you see code that use direct access to database table - use the rule from above.
- do not allow to have duplicated db objects - make a single reusable db objects
