import { LightningElement, api } from 'lwc';
import findNearby from '@salesforce/apex/AccountNearbyService.findNearby';

export default class NearbyFacilitiesByRadius extends LightningElement {
    @api recordId;

    radius = 25;
    maxResults = 50;
    loading = false;
    error;
    records = [];
    noResults = false;

    columns = [
        {
            label: 'Facility Name',
            fieldName: 'recordUrl',
            type: 'url',
            typeAttributes: { label: { fieldName: 'name' }, target: '_self' }
        },
        { label: 'Provider Number', fieldName: 'providerNumber' },
        { label: 'Street', fieldName: 'billingStreet' },
        { label: 'City', fieldName: 'billingCity' },
        { label: 'State', fieldName: 'billingState' },
        { label: 'Postal Code', fieldName: 'billingPostalCode' },
        {
            label: 'Distance (mi)',
            fieldName: 'distanceMiles',
            type: 'number',
            typeAttributes: { minimumFractionDigits: 1, maximumFractionDigits: 1 }
        }
    ];

    handleRadiusChange(event) {
        const val = parseInt(event.target.value, 10);
        this.radius = Number.isNaN(val) ? 25 : val;
    }

    handleMaxResultsChange(event) {
        const val = parseInt(event.target.value, 10);
        this.maxResults = Number.isNaN(val) ? 50 : val;
    }

    async handleSearch() {
        if (!this.recordId) {
            this.error = 'This component must be placed on an Account record page.';
            return;
        }

        this.loading = true;
        this.error = undefined;
        this.noResults = false;

        try {
            const result = await findNearby({
                accountId: this.recordId,
                radiusMiles: this.radius,
                maxResults: this.maxResults
            });

            // Ensure numeric type for distance to render properly in datatable
            this.records = (result || []).map((r) => ({
                ...r,
                distanceMiles: r.distanceMiles != null ? Number(r.distanceMiles) : null
            }));
            this.noResults = this.records.length === 0;
        } catch (e) {
            this.records = [];
            this.noResults = false;
            this.error = (e && e.body && e.body.message) || e.message || 'An error occurred while searching.';
        } finally {
            this.loading = false;
        }
    }
}