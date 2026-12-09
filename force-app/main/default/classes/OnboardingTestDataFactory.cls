/**
 * Shared test data builders used by all onboarding test classes.
 */
@isTest
public class OnboardingTestDataFactory {

    /**
     * Inserts an active (Version 1) Onboarding Template for a department with
     * three Template Tasks: Send Welcome Email (HR, 0 days), Provision Laptop
     * (IT, 3 days) and 1:1 With Manager (Manager, 5 days).
     *
     * @param department Department value for the template
     * @return The inserted Onboarding_Template__c
     */
    public static Onboarding_Template__c createTemplateWithTasks(String department) {
        Onboarding_Template__c tmpl = new Onboarding_Template__c(
            Name = department + ' Onboarding',
            Department__c = department,
            Active__c = true,
            Version__c = 1
        );
        insert tmpl;

        List<Template_Task__c> tasks = new List<Template_Task__c>{
            new Template_Task__c(
                Name = 'Send Welcome Email',
                Task_Type__c = 'HR',
                Days_to_Complete__c = 0,
                Onboarding_Template__c = tmpl.Id
            ),
            new Template_Task__c(
                Name = 'Provision Laptop',
                Task_Type__c = 'IT',
                Days_to_Complete__c = 3,
                Onboarding_Template__c = tmpl.Id
            ),
            new Template_Task__c(
                Name = '1:1 With Manager',
                Task_Type__c = 'Manager',
                Days_to_Complete__c = 5,
                Onboarding_Template__c = tmpl.Id
            )
        };
        insert tasks;

        return tmpl;
    }

    /**
     * Creates an active Standard User with the Onboarding Manager & Task Owner
     * permission set, the way a real Manager or IT user would be set up.
     * Inserted inside System.runAs to avoid mixed setup/non-setup DML errors.
     *
     * @param lastName Last name, also used to build a unique username
     * @return The inserted User
     */
    public static User createTaskOwnerUser(String lastName) {
        Profile standardProfile = [SELECT Id FROM Profile WHERE Name = 'Standard User' LIMIT 1];
        String unique = lastName.toLowerCase() + System.now().getTime() + Math.abs(Crypto.getRandomInteger());
        User u = new User(
            LastName = lastName,
            Alias = lastName.left(8),
            Email = unique + '@onboarding.test',
            Username = unique + '@onboarding.test',
            ProfileId = standardProfile.Id,
            TimeZoneSidKey = 'Asia/Kolkata',
            LocaleSidKey = 'en_US',
            EmailEncodingKey = 'UTF-8',
            LanguageLocaleKey = 'en_US'
        );
        System.runAs(new User(Id = UserInfo.getUserId())) {
            insert u;
            PermissionSet ps = [SELECT Id FROM PermissionSet WHERE Name = 'Onboarding_Manager_Access' LIMIT 1];
            insert new PermissionSetAssignment(AssigneeId = u.Id, PermissionSetId = ps.Id);
        }
        return u;
    }

    /**
     * Returns the template task with the given name from a template.
     *
     * @param templateId Onboarding template Id
     * @param taskName   Template task name, e.g. 'Provision Laptop'
     * @return The matching Template_Task__c
     */
    public static Template_Task__c getTemplateTask(Id templateId, String taskName) {
        return [
            SELECT Id, Name, Default_Assignee__c FROM Template_Task__c
            WHERE Onboarding_Template__c = :templateId AND Name = :taskName
            LIMIT 1
        ];
    }

    /**
     * Returns an Employee's tasks keyed by task name.
     *
     * @param employeeId Employee Id
     * @return Task name -> Onboarding_Task__c (with status, due date and owner)
     */
    public static Map<String, Onboarding_Task__c> tasksByName(Id employeeId) {
        Map<String, Onboarding_Task__c> result = new Map<String, Onboarding_Task__c>();
        for (Onboarding_Task__c t : [
            SELECT Id, Name, Task_Type__c, Status__c, Due_Date__c, Assigned_To__c
            FROM Onboarding_Task__c WHERE Employee__c = :employeeId
        ]) {
            result.put(t.Name, t);
        }
        return result;
    }

    /**
     * Builds (does not insert) an Employee with status Offer Accepted and the
     * running user as Manager, so callers control when the trigger fires.
     *
     * @param department  Department value for the Employee
     * @param joiningDate Joining date used to calculate task due dates
     * @return An unsaved Employee__c record
     */
    public static Employee__c buildEmployee(String department, Date joiningDate) {
        return new Employee__c(
            Name = 'Test Employee',
            Email__c = 'test.employee@example.com',
            Department__c = department,
            Joining_Date__c = joiningDate,
            Status__c = 'Offer Accepted',
            Manager__c = UserInfo.getUserId()
        );
    }
}
