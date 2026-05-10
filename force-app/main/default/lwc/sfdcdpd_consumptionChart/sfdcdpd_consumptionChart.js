import { LightningElement, track } from "lwc";
import { loadScript } from "lightning/platformResourceLoader";
import getConsumptionData from "@salesforce/apex/sfdcdpd_DashboardController.getConsumptionData";
import chartJs from "@salesforce/resourceUrl/sfdcdpd_ChartJs";

const RESOURCE_COLORS = {
    Ingestion: "rgba(1, 118, 211, 0.8)",
    "Segment Refresh": "rgba(4, 132, 75, 0.8)",
    "Identity Resolution": "rgba(234, 0, 30, 0.8)",
    "Calculated Insights": "rgba(255, 183, 27, 0.8)",
    Activation: "rgba(112, 77, 192, 0.8)",
    "Data Transform": "rgba(27, 150, 255, 0.8)",
    Other: "rgba(116, 116, 116, 0.8)",
};

export default class Sfdcdpd_consumptionChart extends LightningElement {
    @track consumptionData = [];
    selectedTimeRange = "7";
    selectedResourceType = "All";
    isLoading = true;
    chartInitialized = false;
    chart;

    get timeRangeOptions() {
        return [
            { label: "Last 24 Hours", value: "1" },
            { label: "Last 7 Days", value: "7" },
            { label: "Last 30 Days", value: "30" },
            { label: "Last 90 Days", value: "90" },
        ];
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

    get hasData() {
        return this.consumptionData && this.consumptionData.length > 0;
    }

    connectedCallback() {
        this.loadChartData();
    }

    renderedCallback() {
        if (this.chartInitialized) {
            return;
        }
        this.chartInitialized = true;

        loadScript(this, chartJs)
            .then(() => {
                this.renderChart();
            })
            .catch((error) => {
                console.error("Error loading Chart.js", error);
            });
    }

    handleTimeRangeChange(event) {
        this.selectedTimeRange = event.detail.value;
        this.loadChartData();
    }

    handleResourceTypeChange(event) {
        this.selectedResourceType = event.detail.value;
        this.loadChartData();
    }

    async loadChartData() {
        this.isLoading = true;
        try {
            this.consumptionData = await getConsumptionData({
                daysBack: parseInt(this.selectedTimeRange, 10),
                resourceType: this.selectedResourceType,
            });
            this.renderChart();
        } catch (error) {
            console.error("Error loading consumption data", error);
        } finally {
            this.isLoading = false;
        }
    }

    renderChart() {
        if (!this.consumptionData || !window.Chart) {
            return;
        }

        const canvas = this.template.querySelector("canvas");
        if (!canvas) {
            return;
        }

        if (this.chart) {
            this.chart.destroy();
        }

        const { labels, datasets } = this.transformDataForChart();

        const ctx = canvas.getContext("2d");
        this.chart = new window.Chart(ctx, {
            type: "line",
            data: { labels, datasets },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                interaction: {
                    mode: "index",
                    intersect: false,
                },
                plugins: {
                    legend: { position: "bottom" },
                    tooltip: {
                        callbacks: {
                            label: (context) =>
                                `${context.dataset.label}: ${context.parsed.y.toLocaleString()} credits`,
                        },
                    },
                },
                scales: {
                    y: {
                        beginAtZero: true,
                        title: { display: true, text: "Credits" },
                    },
                    x: {
                        title: { display: true, text: "Time" },
                    },
                },
            },
        });
    }

    transformDataForChart() {
        const byType = {};
        const allLabels = new Set();

        for (const dp of this.consumptionData) {
            const label = this.formatTimestamp(dp.timestamp);
            allLabels.add(label);

            if (!byType[dp.resourceType]) {
                byType[dp.resourceType] = {};
            }
            byType[dp.resourceType][label] = (byType[dp.resourceType][label] || 0) + dp.credits;
        }

        const labels = Array.from(allLabels);
        const datasets = Object.keys(byType).map((type) => ({
            label: type,
            data: labels.map((l) => byType[type][l] || 0),
            borderColor: RESOURCE_COLORS[type] || RESOURCE_COLORS.Other,
            backgroundColor: (RESOURCE_COLORS[type] || RESOURCE_COLORS.Other).replace("0.8", "0.1"),
            fill: true,
            tension: 0.3,
        }));

        return { labels, datasets };
    }

    formatTimestamp(ts) {
        if (!ts) return "";
        const d = new Date(ts);
        const day = parseInt(this.selectedTimeRange, 10);
        if (day <= 1) {
            return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
        }
        if (day <= 7) {
            return d.toLocaleDateString([], { weekday: "short", hour: "2-digit" });
        }
        return d.toLocaleDateString([], { month: "short", day: "numeric" });
    }
}
