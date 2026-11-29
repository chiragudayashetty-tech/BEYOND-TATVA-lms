// Shared by the Studio WhatsApp page (server) and its forms (browser): keep this file free of "use client".
// What can fill a template blank ({{1}}, {{2}}…). Values come from the LMS when the message is sent.
export const BLANKS = [
  ["{parent_name}", "Parent name"],
  ["{student_name}", "Child's full name"],
  ["{student_first}", "Child's first name"],
  ["{school}", "School"],
  ["{grade}", "Class"],
  ...Object.entries({section:"Section",batch:"Batch",batch_start:"Batch start date",next_number:"Next module number",next_title:"Next module title",next_date:"Next module date",module_number:"Current module number",module_title:"Current module title",module_blurb:"Module description",module_percent:"Video watched (%)",remaining:"Work remaining",m0:"Module 0 status",points:"AI points",rank:"Batch rank",quizzes:"Quizzes passed",assignments:"Assignments submitted",classmates:"Classmates finished",amount:"Payment amount",receipt:"Receipt ID",invite:"Invite code",link:"Course link",days:"Days since sign-up"}).map(([key,name])=>["field:"+key,name]),
  ["input:Offer price","Offer price (enter for each broadcast)"],["input:Full value","Full value (enter for each broadcast)"],
  ["{stage}", "Stage (Lead / Signed up / Paid)"],
];
export const blankLabel = (p) => BLANKS.find(([v]) => v === p)?.[1] ?? `"${p}"`;
