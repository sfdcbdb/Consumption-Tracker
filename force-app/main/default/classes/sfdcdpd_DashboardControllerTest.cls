/**
 * Test class for the Consumption Tracker dashboard controller.
 */
@IsTest
private class sfdcdpd_DashboardControllerTest {

    @TestSetup
    static void setupTestData() {
        List<sfdcdpd_Credit_Usage__c> usageRecords = new List<sfdcdpd_Credit_Usage__c>();
        for (Integer i = 0; i < 24; i++) {
            usageRecords.add(new sfdcdpd_Credit_Usage__c(
                sfdcdpd_Timestamp__c = DateTime.now().addHours(-i),
                sfdcdpd_Resource_Type__c = 'Ingestion',
                sfdcdpd_Credits_Consumed__c = 400 + Math.mod(i * 23, 200),
                sfdcdpd_Job_Name__c = 'Test Job ' + i
            ));
            usageRecords.add(new sfdcdpd_Credit_Usage__c(
                sfdcdpd_Timestamp__c = DateTime.now().addHours(-i),
                sfdcdpd_Resource_Type__c = 'Segment Refresh',
                sfdcdpd_Credits_Consumed__c = 200 + Math.mod(i * 13, 100),
                sfdcdpd_Job_Name__c = 'Segment Job ' + i
            ));
        }
        insert usageRecords;

        sfdcdpd_Alert_Configuration__c config = new sfdcdpd_Alert_Configuration__c(
            Name = 'Test Config',
            sfdcdpd_Resource_Type__c = 'All',
            sfdcdpd_Sigma_Threshold__c = 2.0,
            sfdcdpd_Notification_Channel__c = 'Email',
            sfdcdpd_Is_Active__c = true
        );
        insert config;

        sfdcdpd_Alert_History__c alert = new sfdcdpd_Alert_History__c(
            sfdcdpd_Detected_At__c = DateTime.now().addHours(-1),
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Actual_Value__c = 5000,
            sfdcdpd_Expected_Value__c = 500,
            sfdcdpd_Sigma_Distance__c = 4.5,
            sfdcdpd_Status__c = 'New',
            sfdcdpd_Message__c = 'Test alert message'
        );
        insert alert;
    }

    @IsTest
    static void testGetConsumptionData() {
        Test.startTest();
        List<sfdcdpd_DashboardController.ConsumptionDataPoint> data =
            sfdcdpd_DashboardController.getConsumptionData(7, null);
        Test.stopTest();

        Assert.isTrue(data.size() > 0, 'Should return consumption data');
    }

    @IsTest
    static void testGetConsumptionDataFiltered() {
        Test.startTest();
        List<sfdcdpd_DashboardController.ConsumptionDataPoint> data =
            sfdcdpd_DashboardController.getConsumptionData(7, 'Ingestion');
        Test.stopTest();

        for (sfdcdpd_DashboardController.ConsumptionDataPoint dp : data) {
            Assert.areEqual('Ingestion', dp.resourceType, 'Should only return Ingestion data');
        }
    }

    @IsTest
    static void testGetDashboardSummary() {
        Test.startTest();
        sfdcdpd_DashboardController.DashboardSummary summary =
            sfdcdpd_DashboardController.getDashboardSummary();
        Test.stopTest();

        Assert.isNotNull(summary, 'Summary should not be null');
        Assert.isTrue(summary.creditsToday >= 0, 'Credits today should be non-negative');
        Assert.isTrue(summary.creditsThisMonth >= 0, 'Credits this month should be non-negative');
        Assert.areEqual(1, summary.activeAlerts, 'Should have 1 active alert');
        Assert.isTrue(summary.breakdown.size() > 0, 'Breakdown should have entries');
    }

    @IsTest
    static void testGetAlertHistory() {
        Test.startTest();
        List<sfdcdpd_Alert_History__c> alerts =
            sfdcdpd_DashboardController.getAlertHistory('New', 10);
        Test.stopTest();

        Assert.areEqual(1, alerts.size(), 'Should return 1 new alert');
    }

    @IsTest
    static void testUpdateAlertStatus() {
        sfdcdpd_Alert_History__c alert = [
            SELECT Id FROM sfdcdpd_Alert_History__c LIMIT 1
        ];

        Test.startTest();
        sfdcdpd_DashboardController.updateAlertStatus(alert.Id, 'Acknowledged');
        Test.stopTest();

        alert = [SELECT sfdcdpd_Status__c FROM sfdcdpd_Alert_History__c WHERE Id = :alert.Id];
        Assert.areEqual('Acknowledged', alert.sfdcdpd_Status__c);
    }

    @IsTest
    static void testGetAlertConfigurations() {
        Test.startTest();
        List<sfdcdpd_Alert_Configuration__c> configs =
            sfdcdpd_DashboardController.getAlertConfigurations();
        Test.stopTest();

        Assert.areEqual(1, configs.size(), 'Should return 1 config');
    }

    @IsTest
    static void testSaveAlertConfiguration() {
        sfdcdpd_Alert_Configuration__c newConfig = new sfdcdpd_Alert_Configuration__c(
            Name = 'New Segment Alert',
            sfdcdpd_Resource_Type__c = 'Segment Refresh',
            sfdcdpd_Sigma_Threshold__c = 3.0,
            sfdcdpd_Notification_Channel__c = 'Slack',
            sfdcdpd_Is_Active__c = true
        );

        Test.startTest();
        sfdcdpd_Alert_Configuration__c saved =
            sfdcdpd_DashboardController.saveAlertConfiguration(newConfig);
        Test.stopTest();

        Assert.isNotNull(saved.Id, 'Saved config should have an Id');
    }

    @IsTest
    static void testGetUsageBaselines() {
        sfdcdpd_Usage_Baseline__c baseline = new sfdcdpd_Usage_Baseline__c(
            sfdcdpd_Resource_Type__c = 'Ingestion',
            sfdcdpd_Avg_Hourly__c = 500,
            sfdcdpd_Std_Dev__c = 100,
            sfdcdpd_Sample_Size__c = 168,
            sfdcdpd_Last_Calculated__c = DateTime.now()
        );
        insert baseline;

        Test.startTest();
        List<sfdcdpd_Usage_Baseline__c> baselines =
            sfdcdpd_DashboardController.getUsageBaselines();
        Test.stopTest();

        Assert.isTrue(baselines.size() > 0, 'Should return baselines');
    }
}
