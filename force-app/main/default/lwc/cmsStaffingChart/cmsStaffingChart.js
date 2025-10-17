import { LightningElement, api, wire, track } from 'lwc';
import { getRecord } from 'lightning/uiRecordApi';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { loadScript } from 'lightning/platformResourceLoader';
import ChartJS from '@salesforce/resourceUrl/ChartJS';
import getNursingHomeStaffingAggregates from '@salesforce/apex/CMSDataService.getNursingHomeStaffingAggregates';

// Import Account fields
const ACCOUNT_FIELDS = [
    'Account.Name',
    'Account.ProviderNumber__c'
];

export default class CmsStaffingChart extends LightningElement {
    @api recordId; // Account record ID from the record page
    @track isLoading = true;
    @track errorMessage = '';
    @track hasData = false;

    // Account data
    accountName = '';
    providerNumber = '';

    // Chart instance
    chart;

    // cardTitle to display
    @api cardTitle = 'Contractor Staffing Hour Totals';

    @wire(getRecord, { recordId: '$recordId', fields: ACCOUNT_FIELDS })
    wiredAccount({ error, data }) {
        if (data) {
            this.accountName = data.fields.Name.value;
            this.providerNumber = data.fields.ProviderNumber__c.value;

            if (this.providerNumber) {
                this.loadStaffingData()
            } else {
                this.isLoading = false;
                this.errorMessage = 'No Provider Number found on this Account. Please ensure the Provider Number field is populated.';
            }
        } else if (error) {
            this.isLoading = false;
            this.errorMessage = 'Error loading Account data: ' + error.body.message;
            console.error('Error loading account:', error);
        }
    }

    async loadStaffingData() {
        try {
            this.isLoading = true;
            this.errorMessage = '';

            // Call Apex method to get aggregated staffing data
            const result = await getNursingHomeStaffingAggregates({
                providerNumber: this.providerNumber
            });

            if (result && result.quarters && result.quarters.length > 0) {
                this.chartLabels = result.quarters;
                this.cnaData = result.cna || [];
                this.lpnData = result.lpn || [];
                this.rnData = result.rn || [];
                this.hasData = true;
            } else {
                this.hasData = false;
                this.errorMessage = 'No staffing data found for this provider.';
            }

        } catch (error) {
            this.hasData = false;
            this.errorMessage = 'Error loading CMS data: ' + error.body.message;
            console.error('Error loading staffing data:', error);

            // Show toast notification
            this.dispatchEvent(
                new ShowToastEvent({
                    title: 'Error Loading CMS Data',
                    message: error.body.message,
                    variant: 'error'
                })
            );
        } finally {
            this.isLoading = false;
        }
    }


    async renderedCallback() {
        if (this.hasData && !this.chart && !this.isLoading) {
            // Load the Chart.js library
            await loadScript(this, ChartJS)
                .then(() => {
                    this.initializeChart();
                })
                .catch(error => {
                    console.error('Error loading Chart.js:', error);
                    this.errorMessage = 'Failed to load charting library.';
                });
        }
    }

    getChartConfig() {
        return {
            type: 'bar',
            data: {
                labels: this.chartLabels,
                datasets: [
                    {
                        label: 'CNA Contractor Hours',
                        data: this.cnaData,
                        backgroundColor: 'rgba(255, 99, 132, 0.2)',
                        borderColor: 'rgba(255, 99, 132, 1)',
                        borderWidth: 1
                    },
                    {
                        label: 'LPN Contractor Hours',
                        data: this.lpnData,
                        backgroundColor: 'rgba(54, 162, 235, 0.2)',
                        borderColor: 'rgba(54, 162, 235, 1)',
                        borderWidth: 1
                    },
                    {
                        label: 'RN Contractor Hours',
                        data: this.rnData,
                        backgroundColor: 'rgba(75, 192, 192, 0.2)',
                        borderColor: 'rgba(75, 192, 192, 1)',
                        borderWidth: 1
                    }
                ]
            },
            options: {
                responsive: true,
                scales: {
                    y: {
                        beginAtZero: true,
                        stacked: true,
                        title: {
                            display: true,
                            text: 'Contractor Hours'
                        }
                    },
                    x: {
                        stacked: true, 
                        title: {
                            display: true,
                            text: 'Calendar Quarter'
                        }
                    }
                },
                plugins: {
                    legend: {
                        position: 'top'
                    },
                    title: {
                        display: true,
                        text: `Contractor Staffing Hours - ${this.accountName}`
                    }
                }
            }
        };
    }    

    initializeChart() {
        const ctx = this.template.querySelector('canvas').getContext('2d');

        this.chart = new Chart(ctx, this.getChartConfig());
    }

    disconnectCallback() {
        if (this.chart) {
            this.chart.destroy();
        }
    }

    // Getter for showing chart
    get showChart() {
        return this.hasData && !this.isLoading && !this.errorMessage;
    }

    // Getter for showing no data state
    get showNoData() {
        return !this.isLoading && !this.errorMessage && !this.hasData;
    }
}