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

    /** Creates Engineering and Sales templates; the Sales tasks are renamed so the two are easy to tell apart. */
    private static void createEngineeringAndSalesTemplates() {
        OnboardingTestDataFactory.createTemplateWithTasks('Engineering');
        Onboarding_Template__c sales = OnboardingTestDataFactory.createTemplateWithTasks('Sales');
        List<Template_Task__c> salesTasks = [SELECT Id, Name FROM Template_Task__c WHERE Onboarding_Template__c = :sales.Id];
        for (Template_Task__c tt : salesTasks) {
            tt.Name = 'Sales - ' + tt.Name;
        }
        update salesTasks;
    }

    private static Set<String> taskNames(Id employeeId) {
        return OnboardingTestDataFactory.tasksByName(employeeId).keySet();
    }

    /**
     * When HR corrects the Department, the old department's untouched tasks are
     * removed and the new department's are added; a task already worked on is
     * kept. Switching back restores the old tasks without duplicating the kept one.
     */
    @isTest
    static void testDepartmentChange_replacesUntouchedTasks() {
        createEngineeringAndSalesTemplates();
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        insert emp;

        Onboarding_Task__c laptop = OnboardingTestDataFactory.tasksByName(emp.Id).get('Provision Laptop');
        laptop.Status__c = 'In Progress';
        update laptop;

        Test.startTest();
        emp.Department__c = 'Sales';
        update emp;
        Test.stopTest();

        System.assertEquals(
            new Set<String>{ 'Provision Laptop', 'Sales - Send Welcome Email', 'Sales - Provision Laptop', 'Sales - 1:1 With Manager' },
            taskNames(emp.Id),
            'Untouched Engineering tasks removed, started one kept, Sales tasks added');

        emp.Department__c = 'Engineering';
        update emp;
        System.assertEquals(
            new Set<String>{ 'Provision Laptop', 'Send Welcome Email', '1:1 With Manager' },
            taskNames(emp.Id),
            'Switching back restores Engineering tasks without duplicating the kept one');
    }

    /**
     * The duplicate guard follows the template task, not the name: a task that
     * HR renamed is still recognised and not created again.
     */
    @isTest
    static void testRenamedTaskIsNotDuplicated() {
        createEngineeringAndSalesTemplates();
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        insert emp;

        Onboarding_Task__c laptop = OnboardingTestDataFactory.tasksByName(emp.Id).get('Provision Laptop');
        laptop.Name = 'Provision Laptop (MacBook Pro)';
        laptop.Status__c = 'Completed';
        update laptop;

        Test.startTest();
        emp.Department__c = 'Sales';
        update emp;
        emp.Department__c = 'Engineering';
        update emp;
        Test.stopTest();

        Set<String> names = taskNames(emp.Id);
        System.assert(names.contains('Provision Laptop (MacBook Pro)'));
        System.assert(!names.contains('Provision Laptop'), 'Renamed task must not be recreated');
        System.assertEquals(3, names.size());
    }

    /**
     * Every generated task records the template task it came from, and tasks
     * HR adds by hand are never removed by a Department change.
     */
    @isTest
    static void testTemplateLinkAndHandMadeTasksKept() {
        createEngineeringAndSalesTemplates();
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        insert emp;
        System.assertEquals(0, [
            SELECT COUNT() FROM Onboarding_Task__c WHERE Employee__c = :emp.Id AND Template_Task__c = null
        ], 'Every generated task should be linked to its template task');

        insert new Onboarding_Task__c(
            Name = 'Parking pass', Task_Type__c = 'Admin', Status__c = 'Not Started',
            Due_Date__c = Date.today().addDays(15), Employee__c = emp.Id);

        Test.startTest();
        emp.Department__c = 'Sales';
        update emp;
        Test.stopTest();

        System.assert(taskNames(emp.Id).contains('Parking pass'), 'Hand-made task is kept');
    }

    /**
     * If HR moves an Employee to a department with no template and every
     * remaining task is done, the Employee rolls up to Onboarded instead of
     * being stuck on tasks for the wrong department.
     */
    @isTest
    static void testDepartmentChange_toDepartmentWithoutTemplate_rollsUp() {
        createEngineeringAndSalesTemplates();
        Employee__c emp = OnboardingTestDataFactory.buildEmployee('Engineering', Date.today().addDays(14));
        insert emp;
        Onboarding_Task__c welcome = OnboardingTestDataFactory.tasksByName(emp.Id).get('Send Welcome Email');
        welcome.Status__c = 'Completed';
        update welcome;

        Test.startTest();
        emp.Department__c = 'Marketing'; // no Marketing template
        update emp;
        Test.stopTest();

        System.assertEquals(new Set<String>{ 'Send Welcome Email' }, taskNames(emp.Id));
        System.assertEquals('Onboarded', [SELECT Status__c FROM Employee__c WHERE Id = :emp.Id].Status__c);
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
