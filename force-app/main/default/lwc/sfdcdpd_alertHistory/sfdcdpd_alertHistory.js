import { LightningElement, track } from "lwc";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import getAlertHistory from "@salesforce/apex/sfdcdpd_DashboardController.getAlertHistory";
import updateAlertStatus from "@salesforce/apex/sfdcdpd_DashboardController.updateAlertStatus";

const ACTIONS = [
    { label: "Acknowledge", name: "acknowledge" },
    { label: "Resolve", name: "resolve" },
];

export default class Sfdcdpd_alertHistory extends LightningElement {
    @track alerts = [];
    selectedStatus = "All";
    isLoading = true;
    sortedBy = "sfdcdpd_Detected_At__c";
    sortedDirection = "desc";

    columns = [
        {
            label: "Detected",
            fieldName: "sfdcdpd_Detected_At__c",
            type: "date",
            sortable: true,
            typeAttributes: {
                year: "numeric",
                month: "short",
                day: "2-digit",
                hour: "2-digit",
                minute: "2-digit",
            },
        },
        { label: "Resource", fieldName: "sfdcdpd_Resource_Type__c", sortable: true },
        {
            label: "Actual",
            fieldName: "sfdcdpd_Actual_Value__c",
            type: "number",
            cellAttributes: { alignment: "right" },
        },
        {
            label: "Expected",
            fieldName: "sfdcdpd_Expected_Value__c",
            type: "number",
            cellAttributes: { alignment: "right" },
        },
        {
            label: "Sigma",
            fieldName: "sfdcdpd_Sigma_Distance__c",
            type: "number",
            typeAttributes: { minimumFractionDigits: 1, maximumFractionDigits: 1 },
            cellAttributes: { alignment: "right" },
        },
        { label: "Status", fieldName: "sfdcdpd_Status__c" },
        { type: "action", typeAttributes: { rowActions: ACTIONS } },
    ];

    get statusOptions() {
        return [
            { label: "All Statuses", value: "All" },
            { label: "New", value: "New" },
            { label: "Acknowledged", value: "Acknowledged" },
            { label: "Resolved", value: "Resolved" },
            { label: "Auto-Resolved", value: "Auto-Resolved" },
        ];
    }

    get hasAlerts() {
        return this.alerts && this.alerts.length > 0;
    }

    connectedCallback() {
        this.loadAlerts();
    }

    handleStatusChange(event) {
        this.selectedStatus = event.detail.value;
        this.loadAlerts();
    }

    handleRefresh() {
        this.loadAlerts();
    }

    handleSort(event) {
        this.sortedBy = event.detail.fieldName;
        this.sortedDirection = event.detail.sortDirection;
        this.sortData();
    }

    async handleRowAction(event) {
        const action = event.detail.action;
        const row = event.detail.row;
        const statusMap = {
            acknowledge: "Acknowledged",
            resolve: "Resolved",
        };

        const newStatus = statusMap[action.name];
        if (!newStatus) return;

        try {
            await updateAlertStatus({
                alertId: row.Id,
                newStatus,
            });

            this.dispatchEvent(
                new ShowToastEvent({
                    title: "Success",
                    message: `Alert ${row.Name} marked as ${newStatus}`,
                    variant: "success",
                })
            );

            this.loadAlerts();
        } catch (error) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: "Error",
                    message: error.body?.message || "Failed to update alert",
                    variant: "error",
                })
            );
        }
    }

    async loadAlerts() {
        this.isLoading = true;
        try {
            this.alerts = await getAlertHistory({
                statusFilter: this.selectedStatus,
                limitCount: 50,
            });
            this.sortData();
        } catch (error) {
            console.error("Error loading alerts", error);
        } finally {
            this.isLoading = false;
        }
    }

    sortData() {
        if (!this.alerts || !this.sortedBy) return;
        const reverse = this.sortedDirection === "desc" ? -1 : 1;
        const field = this.sortedBy;
        this.alerts = [...this.alerts].sort((a, b) => {
            const va = a[field] || "";
            const vb = b[field] || "";
            if (va < vb) return -1 * reverse;
            if (va > vb) return 1 * reverse;
            return 0;
        });
    }
}
