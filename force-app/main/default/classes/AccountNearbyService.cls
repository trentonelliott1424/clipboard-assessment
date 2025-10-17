/**
 * @description Service for locating nearby Accounts by distance from a source Account using SOQL DISTANCE on BillingAddress.
 *              Exposes a cacheable AuraEnabled method intended for Lightning (LWC/Aura) consumption.
 *              Enforces guardrails on search radius and result size to protect performance.
 */
public with sharing class AccountNearbyService {
    /**
     * @description DTO returned by findNearby for Lightning consumption.
     * Includes identity, address fields, computed distance in miles, and a Lightning record URL.
     */
    public class NearbyAccount {
        @AuraEnabled public Id id;
        @AuraEnabled public String name;
        @AuraEnabled public String providerNumber;
        @AuraEnabled public String billingStreet;
        @AuraEnabled public String billingPostalCode;
        @AuraEnabled public String billingCity;
        @AuraEnabled public String billingState;
        @AuraEnabled public Decimal distanceMiles;
        @AuraEnabled public String recordUrl;
    }

    // Guardrails
    private static final Decimal MIN_RADIUS = 1; 
    private static final Decimal MAX_RADIUS = 500;

    /**
     * @description Finds Account records within a specified radius (miles) of the origin Account's billing geolocation,
     *              ordered by ascending distance. Applies defaults and guardrail limits.
     *              Cacheable for client performance.
     *
     * @param accountId    The Id of the origin Account (required).
     * @param radiusMiles  Search radius in miles. Defaults to 25 when null. Must be between MIN_RADIUS and MAX_RADIUS.
     * @param maxResults   Maximum rows to return. Defaults to 50 when null. Limited to [1, 200].
     * @return             List of NearbyAccount DTOs populated with id, Name, address fields, computed distanceMiles, and recordUrl.
     *
     * @throws AuraHandledException If accountId is null; if radiusMiles is outside guardrails;
     *                              or if the origin Account lacks Billing geocodes.
     *
     * @example
     *  // Return up to 25 facilities within 10 miles of the given Account
     *  List<AccountNearbyService.NearbyAccount> rows =
     *      AccountNearbyService.findNearby(accId, 10, 25);
     */
    @AuraEnabled(cacheable=true)
    public static List<NearbyAccount> findNearby(Id accountId, Decimal radiusMiles, Integer maxResults) {
        if (accountId == null) {
            throw new AuraHandledException('Account Id is required.');
        }
        // set default radius of 25 miles
        if (radiusMiles == null) radiusMiles = 25;
        if (radiusMiles < MIN_RADIUS || radiusMiles > MAX_RADIUS) {
            throw new AuraHandledException('Radius must be between ' + String.valueOf(MIN_RADIUS) + ' and ' + String.valueOf(MAX_RADIUS) + ' miles.');
        }

        // set default maxResults of 50 and limit of 200
        if (maxResults == null) maxResults = 50;
        if (maxResults < 1) maxResults = 1;
        if (maxResults > 200) maxResults = 200;

        Account currentAccount = [
            SELECT Id, Name, BillingLatitude, BillingLongitude
            FROM Account
            WHERE Id = :accountId
            LIMIT 1
        ];

        if (currentAccount.BillingLatitude == null || currentAccount.BillingLongitude == null) {
            throw new AuraHandledException('This Account has no Billing geocodes. Populate Billing Address and enable geocoding to use this feature.');
        }

        Decimal lat = currentAccount.BillingLatitude;
        Decimal lon = currentAccount.BillingLongitude;

        // Use SOQL geospatial DISTANCE on the BillingAddress compound field
        List<Account> accts = [
            SELECT Id, Name, BillingStreet, BillingCity, BillingState, BillingPostalCode, ProviderNumber__c,
                   DISTANCE(BillingAddress, GEOLOCATION(:lat, :lon), 'mi') distanceMiles
            FROM Account
            WHERE Id != :accountId
              AND BillingLatitude != null AND BillingLongitude != null
              AND DISTANCE(BillingAddress, GEOLOCATION(:lat, :lon), 'mi') < :radiusMiles
            ORDER BY DISTANCE(BillingAddress, GEOLOCATION(:lat, :lon), 'mi')
            LIMIT :maxResults
        ];

        List<NearbyAccount> results = new List<NearbyAccount>();
        for (Account a : accts) {
            NearbyAccount na = new NearbyAccount();
            na.id = a.Id;
            na.name = a.Name;
            na.providerNumber = a.ProviderNumber__c;
            na.billingStreet = a.BillingStreet;
            na.billingPostalCode = a.BillingPostalCode;
            na.billingCity = a.BillingCity;
            na.billingState = a.BillingState;
            na.distanceMiles = (Decimal)a.get('distanceMiles');
            na.recordUrl = '/lightning/r/Account/' + a.Id + '/view';
            results.add(na);
        }
        return results;
    }
}