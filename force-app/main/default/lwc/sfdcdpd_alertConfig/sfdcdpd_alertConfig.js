import { LightningElement, track } from "lwc";
import { ShowToastEvent } from "lightning/platformShowToastEvent";
import getAlertConfigurations from "@salesforce/apex/sfdcdpd_DashboardController.getAlertConfigurations";
import saveAlertConfiguration from "@salesforce/apex/sfdcdpd_DashboardController.saveAlertConfiguration";

const DEFAULT_CONFIG = {
    Name: "",
    sfdcdpd_Resource_Type__c: "All",
    sfdcdpd_Sigma_Threshold__c: 2.0,
    sfdcdpd_Credits_Per_Hour_Limit__c: null,
    sfdcdpd_Notification_Channel__c: "Email",
    sfdcdpd_Is_Active__c: true,
};

export default class Sfdcdpd_alertConfig extends LightningElement {
    @track configurations = [];
    @track editConfig = { ...DEFAULT_CONFIG };
    @track selectedChannels = ["Email"];
    isLoading = true;
    showModal = false;
    isNewConfig = true;

    get hasConfigs() {
        return this.configurations && this.configurations.length > 0;
    }

    get modalTitle() {
        return this.isNewConfig ? "New Alert Rule" : "Edit Alert Rule";
    }

    get resourceTypeOptions() {
        return [
            { label: "All Resources", value: "All" },
            { label: "Ingestion", value: "Ingestion" },
            { label: "Segment Refresh", value: "Segment Refresh" },
            { label: "Identity Resolution", value: "Identity Resolution" },
            { label: "Calculated Insights", value: "Calculated Insights" },
            { label: "Activation", value: "Activation" },
            { label: "Data Transform", value: "Data Transform" },
        ];
    }

    get channelOptions() {
        return [
            { label: "Email", value: "Email" },
            { label: "Slack", value: "Slack" },
            { label: "Custom Notification", value: "Custom Notification" },
            { label: "Platform Event", value: "Platform Event" },
        ];
    }

    connectedCallback() {
        this.loadConfigurations();
    }

    async loadConfigurations() {
        this.isLoading = true;
        try {
            const configs = await getAlertConfigurations();
            this.configurations = configs.map((c) => ({
                ...c,
                statusIcon: c.sfdcdpd_Is_Active__c ? "utility:check" : "utility:close",
                formattedLimit: c.sfdcdpd_Credits_Per_Hour_Limit__c
                    ? c.sfdcdpd_Credits_Per_Hour_Limit__c.toLocaleString() + " credits/hr"
                    : "Not set",
            }));
        } catch (error) {
            console.error("Error loading configurations", error);
        } finally {
            this.isLoading = false;
        }
    }

    handleNewConfig() {
        this.editConfig = { ...DEFAULT_CONFIG };
        this.selectedChannels = ["Email"];
        this.isNewConfig = true;
        this.showModal = true;
    }

    handleEdit(event) {
        const configId = event.currentTarget.dataset.id;
        const config = this.configurations.find((c) => c.Id === configId);
        if (config) {
            this.editConfig = { ...config };
            this.selectedChannels = config.sfdcdpd_Notification_Channel__c
                ? config.sfdcdpd_Notification_Channel__c.split(";")
                : [];
            this.isNewConfig = false;
            this.showModal = true;
        }
    }

    handleCloseModal() {
        this.showModal = false;
    }

    handleFieldChange(event) {
        const field = event.currentTarget.dataset.field;
        this.editConfig = { ...this.editConfig, [field]: event.detail.value };
    }

    handleChannelChange(event) {
        this.selectedChannels = event.detail.value;
    }

    handleToggleActive(event) {
        this.editConfig = { ...this.editConfig, sfdcdpd_Is_Active__c: event.target.checked };
    }

    async handleSave() {
        const configToSave = {
            ...this.editConfig,
            sfdcdpd_Notification_Channel__c: this.selectedChannels.join(";"),
        };

        // Remove UI-only fields
        delete configToSave.statusIcon;
        delete configToSave.formattedLimit;

        try {
            await saveAlertConfiguration({ config: configToSave });

            this.dispatchEvent(
                new ShowToastEvent({
                    title: "Success",
                    message: "Alert configuration saved.",
                    variant: "success",
                })
            );

            this.showModal = false;
            this.loadConfigurations();
        } catch (error) {
            this.dispatchEvent(
                new ShowToastEvent({
                    title: "Error",
                    message: error.body?.message || "Failed to save configuration",
                    variant: "error",
                })
            );
        }
    }
}
