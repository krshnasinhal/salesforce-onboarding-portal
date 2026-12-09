/**
 * Unit tests for OnboardingProgressController.getProgress.
 * Runs as a Manager (Onboarding Manager & Task Owner permission set), the
 * person who actually uses the tracker, so WITH USER_MODE and the
 * Private sharing model are exercised for real.
 */
@isTest
private class OnboardingProgressControllerTest {

    /**
     * With 1 of 3 tasks Completed, the controller returns 3 total tasks,
     * 1 completed, 33% complete, and each task's owner.
     */
    @isTest
    static void testGetProgress_partiallyComplete() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today());
        emp.Manager__c = manager.Id;
        insert emp;

        List<Onboarding_Task__c> tasks = [SELECT Id FROM Onboarding_Task__c WHERE Employee__c = :emp.Id];
        tasks[0].Status__c = 'Completed';
        update tasks[0];

        OnboardingProgressController.ProgressResult result;
        Test.startTest();
        System.runAs(manager) {
            result = OnboardingProgressController.getProgress(emp.Id);
        }
        Test.stopTest();

        System.assertEquals(3, result.totalTasks);
        System.assertEquals(1, result.completedTasks);
        System.assertEquals(33, result.percentComplete);
        System.assertEquals(3, result.tasks.size());
        System.assertNotEquals(null, result.tasks[0].Assigned_To__r, 'Each task should come back with its owner');
    }

    /**
     * An Employee with no tasks returns 0 tasks and 0% complete
     * (no divide-by-zero).
     */
    @isTest
    static void testGetProgress_noTasks() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Marketing', Date.today());
        emp.Manager__c = manager.Id;
        insert emp; // no template -> no tasks generated

        OnboardingProgressController.ProgressResult result;
        Test.startTest();
        System.runAs(manager) {
            result = OnboardingProgressController.getProgress(emp.Id);
        }
        Test.stopTest();

        System.assertEquals(0, result.totalTasks);
        System.assertEquals(0, result.percentComplete);
        System.assertEquals(0, result.tasks.size());
    }

    /**
     * A Manager asking for another Manager's new hire gets no tasks back,
     * because they can't see that Employee.
     */
    @isTest
    static void testGetProgress_otherManagersHireIsHidden() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        User otherManager = OnboardingTestDataFactory.createTaskOwnerUser('OtherMgr');
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today());
        emp.Manager__c = otherManager.Id;
        insert emp;

        OnboardingProgressController.ProgressResult result;
        Test.startTest();
        System.runAs(manager) {
            result = OnboardingProgressController.getProgress(emp.Id);
        }
        Test.stopTest();

        System.assertEquals(0, result.totalTasks, 'Tasks follow the Employee sharing');
    }
}
