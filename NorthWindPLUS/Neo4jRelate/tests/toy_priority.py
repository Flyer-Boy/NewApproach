"""A small graph for the v2.3.4 priority-PO tests: the PO state collections, one supplier with its own collections,
the approver, buyer, warehouse and finance roles, one product, and two kinds of PO.

Costs (qty x UnitPrice 10 x discount 0.7):
  PO-N1     700        in NewPoS, a normal PO L1 can approve
  PO-P-OLD  700,000    in PriorityPoS since yesterday, raised for CO-1; above the L3 limit of 500,000
  PO-P-NEW  1,400      in PriorityPoS since an hour ago, raised for CO-2
  PO-A1     1,400      in ApprovedPoS, a normal PO waiting to be submitted to the supplier
"""

TOY_PRIORITY = """
CREATE (pos:PoS {Name:"PoS"}),
  (pos)-[:HAS_NEW_PO_STATE]->(n:NewPoS {Name:"NewPoS"}),
  (pos)-[:HAS_PRIORITY_PO_STATE]->(pr:PriorityPoS {Name:"PriorityPoS"}),
  (pos)-[:HAS_APPROVED_PO_STATE]->(a:ApprovedPoS {Name:"ApprovedPoS"}),
  (pos)-[:HAS_REJECTED_PO_STATE]->(:RejectedPoS {Name:"RejectedPoS"}),
  (pos)-[:HAS_SUBMITTED_PO_STATE]->(:SubmittedPoS {Name:"SubmittedPoS"}),
  (pos)-[:HAS_CLOSED_PO_STATE]->(:ClosedPoS {Name:"ClosedPoS"}),
  (l1:RolE {Title:"Level1Approver", ApprovalBase:0.00, ApprovalLimit:5000.00}),
  (l2:RolE {Title:"Level2Approver", ApprovalBase:5000.00, ApprovalLimit:12500.00}),
  (l3:RolE {Title:"Level3Approver", ApprovalBase:12500.00, ApprovalLimit:500000.00}),
  (l1)-[:IS_ACTIVE_ROLE {StartDate:datetime()}]->(:Employee {EmployeeID:"12"}),
  (l2)-[:IS_ACTIVE_ROLE {StartDate:datetime()}]->(:Employee {EmployeeID:"13"}),
  (l3)-[:IS_ACTIVE_ROLE {StartDate:datetime()}]->(:Employee {EmployeeID:"14"}),
  (:RolE {Title:"Buyer"})-[:IS_ACTIVE_ROLE {StartDate:datetime()}]->(:Employee {EmployeeID:"20"}),
  (:RolE {Title:"WarehouseClerk"})-[:IS_ACTIVE_ROLE {StartDate:datetime()}]->(:Employee {EmployeeID:"21"}),
  (:RolE {Title:"Finance"})-[:IS_ACTIVE_ROLE {StartDate:datetime()}]->(:Employee {EmployeeID:"22"}),
  (s:Supplier {SupplierID:"1"}),
  (s)-[:HAS_SUPPLIER_NEW_PENDING_POS]->(:SupplierNewPoS {Name:"SupplierNewPoS"}),
  (s)-[:HAS_SUPPLIER_OPEN_POS]->(:SupplierOpenPoS {Name:"SupplierOpenPoS"}),
  (s)-[:HAS_SUPPLIER_CLOSED_POS]->(:SupplierClosedPoS {Name:"SupplierClosedPoS"}),
  (p:Product {ProductID:"1", ProductName:"Chai", UnitPrice:10.0}),
  (p)-[:HAS_INVENTORY_LEVEL]->(:InventoryLevel {UnitsInStock:0}),
  (p)-[:HAS_SUPPLY_ORDER]->(:OrderLevel {UnitsOnOrder:0}),
  (co1:Order {OrderID:"CO-1"}), (co2:Order {OrderID:"CO-2"}),
  (n)-[:IS_NEW_PO_STATE]->(n1:PurchaseOrder {PONumber:"PO-N1", PODate:datetime()})-[:HAS_PO_ITEM {POqt:100, POPriceDiscount:0.7}]->(p),
  (pr)-[:IS_PRIORITY_PO_STATE {Date:datetime() - duration({days:1})}]->(old:PurchaseOrder {PONumber:"PO-P-OLD", PODate:datetime()})-[:HAS_PO_ITEM {POqt:100000, POPriceDiscount:0.7}]->(p),
  (pr)-[:IS_PRIORITY_PO_STATE {Date:datetime() - duration({hours:1})}]->(new:PurchaseOrder {PONumber:"PO-P-NEW", PODate:datetime()})-[:HAS_PO_ITEM {POqt:200, POPriceDiscount:0.7}]->(p),
  (a)-[:IS_APPROVED_PO_STATE {Date:datetime()}]->(a1:PurchaseOrder {PONumber:"PO-A1", PODate:datetime()})-[:HAS_PO_ITEM {POqt:200, POPriceDiscount:0.7}]->(p),
  (old)-[:PRIORITY_FOR {Date:datetime(), Source:"ui"}]->(co1),
  (new)-[:PRIORITY_FOR {Date:datetime(), Source:"ui"}]->(co2),
  (n1)-[:PO_FOR_SUPPLIER]->(s), (old)-[:PO_FOR_SUPPLIER]->(s), (new)-[:PO_FOR_SUPPLIER]->(s), (a1)-[:PO_FOR_SUPPLIER]->(s)
"""
