@IsTest
/**
 * @description Tests for AccountNearbyService
 */
private class AccountNearbyServiceTest {
    @testSetup
    /**
     * @description Creates origin and sample nearby/far Accounts for tests.
     */
    static void setupData() {
        // Current account (origin point)
        Account current = new Account(
            Name = 'Current',
            BillingStreet = '123 Test St',
            BillingCity = 'Testville',
            BillingState = 'NY',
            BillingPostalCode = '10001',
            BillingCountry = 'US',
            BillingLatitude = 40.0,
            BillingLongitude = -74.0
        );
        // Nearby within ~3.5 miles
        Account a1 = new Account(
            Name = 'A1 Near',
            BillingCity = 'Near City 1',
            BillingState = 'NY',
            BillingLatitude = 40.05,
            BillingLongitude = -74.0
        );
        // Nearby within ~20.7 miles
        Account a2 = new Account(
            Name = 'A2 Near',
            BillingCity = 'Near City 2',
            BillingState = 'NY',
            BillingLatitude = 40.3,
            BillingLongitude = -74.0
        );
        // Far (~69 miles) - should be excluded for 25-mile radius
        Account a3 = new Account(
            Name = 'A3 Far',
            BillingCity = 'Far City',
            BillingState = 'NY',
            BillingLatitude = 41.0,
            BillingLongitude = -74.0
        );
        insert new List<Account>{ current, a1, a2, a3 };
    }

    @IsTest
    /**
     * @description Verifies results within radius, sorted by distance, excludes origin, sets recordUrl, positive distance.
     */
    static void testFindNearbyWithinRadius() {
        Account current = [SELECT Id FROM Account WHERE Name = 'Current' LIMIT 1];

        Test.startTest();
        List<AccountNearbyService.NearbyAccount> res = AccountNearbyService.findNearby(current.Id, 25, 10);
        Test.stopTest();

        System.assertEquals(2, res.size(), 'Two accounts should be within 25 miles');
        System.assertEquals('A1 Near', res[0].name, 'Closest should be A1 Near');
        System.assertEquals('A2 Near', res[1].name, 'Second should be A2 Near');
        for (AccountNearbyService.NearbyAccount r : res) {
            System.assertNotEquals(current.Id, r.id, 'Result must exclude current account');
            System.assert(r.distanceMiles != null && r.distanceMiles > 0, 'Distance should be positive');
            System.assertNotEquals(null, r.recordUrl, 'Record URL should be populated');
        }
    }

    @IsTest
    /**
     * @description Verifies out-of-range radius throws AuraHandledException.
     */
    static void testRadiusGuardrails() {
        Account current = [SELECT Id FROM Account WHERE Name = 'Current' LIMIT 1];
        try {
            AccountNearbyService.findNearby(current.Id, 0, 10);
            System.assert(false, 'Expected AuraHandledException for invalid radius');
        } catch (AuraHandledException e) {
            System.assert(true, 'Caught AuraHandledException as expected');
        }
    }

@IsTest
/**
 * @description Verifies null accountId throws AuraHandledException.
 */
static void testNullAccount() {
    try {
        AccountNearbyService.findNearby(null, 25, 10);
        System.assert(false, 'Expected AuraHandledException for missing Account Id');
    } catch (AuraHandledException e) {
        System.assert(true, 'Caught AuraHandledException as expected');
    }
}
    @IsTest
    /**
     * @description Verifies missing Billing geocodes throws AuraHandledException.
     */
    static void testNoGeoCode() {
        Account noGeo = new Account(Name = 'NoGeo');
        insert noGeo;
        try {
            AccountNearbyService.findNearby(noGeo.Id, 25, 10);
            System.assert(false, 'Expected AuraHandledException for missing geocodes');
        } catch (AuraHandledException e) {
            System.assert(true, 'Caught AuraHandledException as expected');
        }
    }
}