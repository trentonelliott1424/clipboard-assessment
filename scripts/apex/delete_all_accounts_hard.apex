// WARNING: Irreversible hard delete of ALL Account records.
// Requires: Modify All Data + Bulk API Hard Delete permissions for the running user.
// Runs in batches to avoid governor limits. Also empties recycle bin for Accounts.

Integer batchSize = 1000;

// 1) Try to hard delete via Database.delete with allOrNone = false in chunks.
//    If hard delete permission is enabled, this will permanently remove records.
while (true) {
    List<Account> toDelete = [SELECT Id FROM Account LIMIT :batchSize];
    if (toDelete.isEmpty()) break;

    Database.DeleteResult[] dr = Database.delete(toDelete, false);
    Integer success = 0, failures = 0;
    for (Database.DeleteResult r : dr) {
        if (r.isSuccess()) success++;
        else failures++;
    }
    System.debug(LoggingLevel.WARN, 'Deleted batch - Success: ' + success + ', Failures: ' + failures);

    // Safety yield
    if (Limits.getCpuTime() > 9000 || Limits.getDmlRows() > 9000) break;
}

// 2) Empty recycle bin for any Accounts that may have gone to recycle bin (fallback).
//    Note: emptyRecycleBin performs a hard purge of records in recycle bin.
List<Account> binAccounts = [SELECT Id FROM Account ALL ROWS WHERE IsDeleted = true LIMIT 10000];
while (!binAccounts.isEmpty()) {
    Database.EmptyRecycleBinResult[] er = Database.emptyRecycleBin(binAccounts);
    Integer purged = 0, purgeFail = 0;
    for (Database.EmptyRecycleBinResult r : er) {
        if (r.isSuccess()) purged++;
        else purgeFail++;
    }
    System.debug(LoggingLevel.WARN, 'Purged from recycle bin - Success: ' + purged + ', Failures: ' + purgeFail);

    binAccounts = [SELECT Id FROM Account ALL ROWS WHERE IsDeleted = true LIMIT 10000];
}

System.debug(LoggingLevel.ERROR, 'Completed hard delete process for Account records.');
