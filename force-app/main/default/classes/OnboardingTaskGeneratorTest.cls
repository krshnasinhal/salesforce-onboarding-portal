/**
 * Unit tests for OnboardingTaskGenerator and EmployeeTrigger: task generation
 * on insert, no-template handling, bulk inserts and department changes.
 */
@isTest
private class OnboardingTaskGeneratorTest {

    /**
     * Inserting an Employee creates one task per template task, with Due Date
     * = Joining Date + Days to Complete, and moves the Employee to In Progress.
     */
    @isTest
    static void testTasksGeneratedFromTemplate() {
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Date joinDate = Date.today().addDays(14);

        Test.startTest();
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', joinDate);
        insert emp; // fires EmployeeTrigger -> OnboardingTaskGenerator
        Test.stopTest();

        List<Onboarding_Task__c> tasks = [
            SELECT Id, Name, Due_Date__c, Task_Type__c FROM Onboarding_Task__c
            WHERE Employee__c = :emp.Id
        ];
        System.assertEquals(3, tasks.size(), 'Expected 3 tasks cloned from the template');

        for (Onboarding_Task__c t : tasks) {
            if (t.Name == 'Provision Laptop') {
                System.assertEquals(joinDate.addDays(3), t.Due_Date__c);
            }
        }

        Employee__c updated = [SELECT Status__c FROM Employee__c WHERE Id = :emp.Id];
        System.assertEquals('In Progress', updated.Status__c, 'Status should flip once first task is created');
    }

    /**
     * An Employee whose Department has no template gets no tasks and keeps
     * the Offer Accepted status.
     */
    @isTest
    static void testNoMatchingTemplate_noTasksCreated() {
        Date joinDate = Date.today().addDays(7);

        Test.startTest();
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Marketing', joinDate);
        insert emp; // no template exists for Marketing
        Test.stopTest();

        List<Onboarding_Task__c> tasks = [SELECT Id FROM Onboarding_Task__c WHERE Employee__c = :emp.Id];
        System.assertEquals(0, tasks.size());

        Employee__c updated = [SELECT Status__c FROM Employee__c WHERE Id = :emp.Id];
        System.assertEquals('Offer Accepted', updated.Status__c, 'Status should not change with no tasks');
    }

    /**
     * Inserting 50 Employees in one transaction creates 150 tasks without
     * hitting governor limits (bulkification check).
     */
    @isTest
    static void testBulkInsert() {
        OnboardingTestDataFactory.createTemplateWithTasks('Sales');
        Date joinDate = Date.today().addDays(10);

        List<Employee__c> employees = new List<Employee__c>();
        for (Integer i = 0; i < 50; i++) {
            employees.add(OnboardingTestDataFactory.buildEmployee('Sales', joinDate));
        }

        Test.startTest();
        insert employees;
        Test.stopTest();

        List<Onboarding_Task__c> tasks = [SELECT Id FROM Onboarding_Task__c];
        System.assertEquals(150, tasks.size(), '50 employees x 3 template tasks each');
    }

    /**
     * When HR changes an Employee's Department after creation,
     * the new department's tasks are added, existing tasks are kept, and
     * switching back does not create duplicates.
     */
    @isTest
    static void testDepartmentChange_addsNewTasksWithoutDuplicates() {
        // Engineering template (3 tasks from the factory)
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');

        // Sales template: the factory likely reuses the same task names, so
        // rename the Sales template's tasks to make them distinct. We find them
        // as "the Template Tasks that didn't exist before this call".
        Set<Id> existingTemplateTaskIds = new Map<Id, Template_Task__c>(
            [SELECT Id FROM Template_Task__c]
        ).keySet();
        OnboardingTestDataFactory.createTemplateWithTasks('Sales');
        List<Template_Task__c> salesTemplateTasks = [
            SELECT Id, Name FROM Template_Task__c WHERE Id NOT IN :existingTemplateTaskIds
        ];
        for (Template_Task__c tt : salesTemplateTasks) {
            tt.Name = 'Sales - ' + tt.Name;
        }
        update salesTemplateTasks;

        // Employee created in Engineering -> 3 Engineering tasks
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        insert emp;
        System.assertEquals(3, [SELECT COUNT() FROM Onboarding_Task__c WHERE Employee__c = :emp.Id],
            'Engineering tasks should be generated on insert');

        // HR corrects the department -> Sales tasks are added, Engineering tasks kept
        Test.startTest();
        emp.Department__c = 'Sales';
        update emp;
        Test.stopTest();

        System.assertEquals(3 + salesTemplateTasks.size(),
            [SELECT COUNT() FROM Onboarding_Task__c WHERE Employee__c = :emp.Id],
            'Department change should add the new department\'s tasks and keep existing ones');

        // Switching back must not duplicate the Engineering tasks
        emp.Department__c = 'Engineering';
        update emp;
        System.assertEquals(3 + salesTemplateTasks.size(),
            [SELECT COUNT() FROM Onboarding_Task__c WHERE Employee__c = :emp.Id],
            'Switching back should not create duplicate tasks');
    }

    /**
     * Each generated task gets an owner: Manager tasks go to the Employee's
     * Manager, tasks with a Default Assignee go to that user, and the rest go
     * to the template owner.
     */
    @isTest
    static void testTaskOwnersAssignedByType() {
        User manager = OnboardingTestDataFactory.createTaskOwnerUser('Manager');
        User itAdmin = OnboardingTestDataFactory.createTaskOwnerUser('ITAdmin');
        Onboarding_Template__c tmpl = OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Template_Task__c laptop = OnboardingTestDataFactory.getTemplateTask(tmpl.Id, 'Provision Laptop');
        laptop.Default_Assignee__c = itAdmin.Id;
        update laptop;

        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        emp.Manager__c = manager.Id;

        Test.startTest();
        insert emp;
        Test.stopTest();

        Map<String, Onboarding_Task__c> tasks = OnboardingTestDataFactory.tasksByName(emp.Id);
        System.assertEquals(manager.Id, tasks.get('1:1 With Manager').Assigned_To__c, 'Manager task -> Manager');
        System.assertEquals(itAdmin.Id, tasks.get('Provision Laptop').Assigned_To__c, 'IT task -> Default Assignee');
        System.assertEquals(UserInfo.getUserId(), tasks.get('Send Welcome Email').Assigned_To__c,
            'No Default Assignee -> template owner');
    }

    /**
     * When the Joining Date slips, open tasks move by the same number of days;
     * completed tasks keep their original due date.
     */
    @isTest
    static void testJoiningDateChange_shiftsOpenTaskDueDates() {
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Date originalStart = Date.today().addDays(14);
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', originalStart);
        insert emp;

        Map<String, Onboarding_Task__c> before = OnboardingTestDataFactory.tasksByName(emp.Id);
        Onboarding_Task__c welcome = before.get('Send Welcome Email');
        welcome.Status__c = 'Completed';
        update welcome;

        Test.startTest();
        emp.Joining_Date__c = originalStart.addDays(7);
        update emp;
        Test.stopTest();

        Map<String, Onboarding_Task__c> after = OnboardingTestDataFactory.tasksByName(emp.Id);
        System.assertEquals(before.get('Provision Laptop').Due_Date__c.addDays(7),
            after.get('Provision Laptop').Due_Date__c, 'Open task should move 7 days');
        System.assertEquals(before.get('1:1 With Manager').Due_Date__c.addDays(7),
            after.get('1:1 With Manager').Due_Date__c, 'Open task should move 7 days');
        System.assertEquals(welcome.Due_Date__c, after.get('Send Welcome Email').Due_Date__c,
            'Completed task should keep its due date');
    }

    /**
     * Moving the Joining Date earlier moves open tasks earlier too.
     */
    @isTest
    static void testJoiningDateMovedEarlier_shiftsBack() {
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Date originalStart = Date.today().addDays(30);
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', originalStart);
        insert emp;

        Test.startTest();
        emp.Joining_Date__c = originalStart.addDays(-5);
        update emp;
        Test.stopTest();

        System.assertEquals(originalStart.addDays(-5).addDays(3),
            OnboardingTestDataFactory.tasksByName(emp.Id).get('Provision Laptop').Due_Date__c);
    }

    /**
     * Changing the Manager moves the open Manager task to the new Manager,
     * gives the new Manager access and removes the old Manager's access.
     */
    @isTest
    static void testManagerChange_reassignsManagerTaskAndAccess() {
        User oldManager = OnboardingTestDataFactory.createTaskOwnerUser('OldMgr');
        User newManager = OnboardingTestDataFactory.createTaskOwnerUser('NewMgr');
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        emp.Manager__c = oldManager.Id;
        insert emp;

        Test.startTest();
        emp.Manager__c = newManager.Id;
        update emp;
        Test.stopTest();

        System.assertEquals(newManager.Id,
            OnboardingTestDataFactory.tasksByName(emp.Id).get('1:1 With Manager').Assigned_To__c);
        Set<Id> sharedWith = new Set<Id>();
        for (Employee__Share sh : [
            SELECT UserOrGroupId FROM Employee__Share
            WHERE ParentId = :emp.Id AND RowCause = :EmployeeSharingService.ROW_CAUSE
        ]) {
            sharedWith.add(sh.UserOrGroupId);
        }
        System.assert(sharedWith.contains(newManager.Id), 'New Manager should have access');
        System.assert(!sharedWith.contains(oldManager.Id), 'Old Manager should lose access');
    }
}
