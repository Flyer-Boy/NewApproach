// GRAPH TYPE schema for the NorthWind PLUS Graph Data Model (v2.3.4).
// v2.3.4: Priority Purchase Orders, raised to free Customer Orders stuck in the fulfillment queue:
//   - New state: PriorityPoS (HAS_PRIORITY_PO_STATE, IS_PRIORITY_PO_STATE). Level 3 approves these directly.
//   - New PRIORITY_FOR (Date, Source) from the PurchaseOrder to each Order it was raised to free.
//   Nothing existing changes, so data written before v2.3.4 stays valid.
//   - Correction: IS_ACTIVE_ROLE holds only StartDate (the role held now); its unused EndDate is removed.
//     A role that ends becomes WAS_PAST_ROLE (StartDate, EndDate, Comment -- all required). Declared, not yet
//     created by any script (see note 7).
// v2.3.3: audit trail for agents and people acting side by side with the simulation loops:
//   - PO_CREATED_BY gets Date, Justification and Source; HAS_PO_ITEM gets RecommendedQt (what an agent proposed,
//     next to POqt, what was ordered); HAS_PREVIOUS_PO gets Date and Source.
//   - Source ("simulation" | "agent" | "ui") on every decision relationship (L1/L2/L3 approvals and rejections, Buyer PO
//     and RFQ decisions, warehouse delivery and fulfillment, finance payment, PO cancellation).
//   - New state: CancelledPoS (HAS_CANCELLED_PO_STATE, IS_CANCELLED_PO_STATE) and PO_CANCELLED_BY, for a rejected PO
//     the Procurement Assistant decides not to resubmit.
//   All new properties are optional, so data written before v2.3.3 stays valid.
// v2.3.2: adds the PolicyChange node (audit record of every L1/L2/L3 approval-band change) and its
// REQUESTED_BY / CHANGED_ROLE relationships, plus the ProcurementPolicyAdmin RolE (data only -- see note 4).
// Matches NorthWind_PLUS_Graph_Data_Model_Import_v2.3.4.cypher and the
// NorthwindPlus_Stress_Test.py harness: every node/relationship below is
// created by one of them (including HAS_WAREHOUSE_FULFILLMENT on Order,
// written by order fulfillment). All date/time properties are ZONED DATETIME.
// Requires Neo4j GRAPH TYPE support (preview in Neo4j 2026.02 / Cypher 25).
// Run it AFTER the import script.
//
// -----------------------------------------------------------------------
// KNOWN ISSUES -- read before using
// -----------------------------------------------------------------------
// 1. RESOLVED: HAS_CLOSED_PO_STATE was previously used for two different
//    edges -- (PoS)->(ClosedPoS) collection membership, and
//    (ClosedPoS)->(PurchaseOrder) instance state. HAS_CLOSED_PO_STATE is now
//    only the collection-membership edge; the instance-level edge is
//    IS_CLOSED_PO_STATE. Applied in the v2.3.1 import script and in every
//    stress-test harness (Neo4j, Memgraph, FalkorDB).
//
// 2. RESOLVED: ShipInfo.ShippedDate is NOT NULL, using a far-future sentinel date
//    (9999-12-31) for Orders that haven't shipped -- not left nullable.
//    Open vs. Fulfilled state is determined once, at import, by which
//    relationship (IS_OPEN_ORDER_STATE / IS_FULFILLED_ORDER_STATE) gets
//    created; after that, ShippedDate's value (real or sentinel) has no
//    further role in determining state -- consistent with the model's
//    own principle that state lives in relationships, not properties.
//
// 3. SupplierNewPoS, SupplierOpenPoS, SupplierClosedPoS, PoNewRFQ, and
//    PoRejectedRFQ are NOT singletons like the other Collection nodes --
//    one instance is created PER Supplier (the first three) or PER
//    PurchaseOrder (the last two). They now carry a Name property (added
//    later, matching their label as a type descriptor), but that value is
//    IDENTICAL across every instance -- every Supplier's own SupplierNewPoS
//    node has Name:"SupplierNewPoS", the same as every other Supplier's.
//    That's not a unique identifier, so no REQUIRE/KEY is declared on it --
//    doing so would require uniqueness that doesn't exist. If a genuine
//    per-instance key is ever wanted, it would need to be generated at
//    creation time (e.g. Name: s.SupplierID + "-SupplierNewPoS"), which
//    would also require a matching change in the main import script.
//
// 4. RolE.ApprovalBase/ApprovalLimit only exist on Level1/2/3Approver;
//    every other RolE (including all CSV-imported Northwind titles like
//    "Sales Representative", and the v2.3.2 ProcurementPolicyAdmin) has only
//    Title/Description/Rules. Declared as optional below.
//
// 5. PendingSupplierS/RejectedSupplierS (and their IS_SUPPLIER_PENDING_
//    STATE/IS_SUPPLIER_REJECTED_STATE instance edges) and
//    OrderStatusCanceleD are declared for completeness -- none are
//    currently exercised by the script (no Supplier vetting workflow or
//    Order cancellation path exists yet), matching the same "declared but
//    unused" pattern as the original Northwind model's OrderStatusCanceleD.
//
// 6. Naming exception: the supplier-side "closed" instance edge is
//    HAS_SUPPLIER_CLOSED_PO_STATE, (SupplierClosedPoS)->(PurchaseOrder),
//    while its siblings are IS_SUPPLIER_NEW_PO_STATE / IS_SUPPLIER_OPEN_PO_STATE.
//    This schema declares what the scripts actually create. Renaming it to
//    IS_SUPPLIER_CLOSED_PO_STATE would need the same change in the import
//    script, all three harnesses and the RDF ontology.
//
// 7. WAS_PAST_ROLE is declared but not yet created by any script: no
//    role-change template exists yet. When one is added, it deletes the
//    IS_ACTIVE_ROLE edge, creates WAS_PAST_ROLE with the period and the
//    reason, and creates the new IS_ACTIVE_ROLE, in one transaction.
//    The "ar.EndDate IS NULL" checks in the import script templates,
//    agent/aura.py and api/main.py are now redundant (always true) and
//    can be removed.
// -----------------------------------------------------------------------

ALTER CURRENT GRAPH TYPE SET {};

ALTER CURRENT GRAPH TYPE SET {

// *******   Entity (Proper Noun Node) Definitions   *******

(c:ProductCategorY => {
    CategoryID :: STRING NOT NULL,
    CategoryName :: STRING NOT NULL,
    Description :: STRING
     }) REQUIRE (c.CategoryID) IS KEY,

(s:Supplier => {
    SupplierID :: STRING NOT NULL,
    CompanyName :: STRING NOT NULL,
    HomePage :: STRING
     }) REQUIRE (s.SupplierID) IS KEY,

(p:Product => {
    ProductID :: STRING NOT NULL,
    ProductName :: STRING NOT NULL,
    UnitPrice :: FLOAT,
    QuantityPerUnit :: STRING
     }) REQUIRE (p.ProductID) IS KEY,

// ContactName/ContactTitle optional -- see the main script's own
// "Add a new Customer" example, which sets them directly on Customer
// alongside a separate Contact node (a known ontology-purity gap flagged
// earlier, not fixed here).
(cu:Customer => {
    CustomerID :: STRING NOT NULL,
    CompanyName :: STRING NOT NULL,
    ContactName :: STRING,
    ContactTitle :: STRING
     }) REQUIRE (cu.CustomerID) IS KEY,

// HireDate/PhotoPath only exist on CSV-imported Employees; Extension
// exists on both CSV-imported and demo-added Employees (Adam Smith, etc.).
(e:Employee => {
    EmployeeID :: STRING NOT NULL,
    Email :: STRING NOT NULL,
    Extension :: STRING,
    HireDate :: STRING,
    PhotoPath :: STRING
     }) REQUIRE (e.EmployeeID) IS KEY,

// No identifying property. TitleOfCourtesy only exists on CSV-imported
// Employees' Person nodes, not the demo-added ones.
(:Person => {
    FirstName :: STRING NOT NULL,
    LastName :: STRING NOT NULL,
    TitleOfCourtesy :: STRING,
    BirthDate :: STRING,
    PersonalPhone :: STRING,
    PersonalEmail :: STRING
     }),

(t:Territory => {
    TerritoryID :: STRING NOT NULL,
    TerritoryDescription :: STRING
     }) REQUIRE (t.TerritoryID) IS KEY,

(rg:Regions => {
    RegionID :: STRING NOT NULL,
    RegionDescription :: STRING
     }) REQUIRE (rg.RegionID) IS KEY,

(sh:Shipper => {
    ShipperID :: STRING NOT NULL,
    CompanyName :: STRING NOT NULL,
    Phone :: STRING
     }) REQUIRE (sh.ShipperID) IS KEY,

// OrderDate/RequiredDate now consistently ZONED DATETIME on both
// creation paths (CSV import and the random-order demo/loop).
(o:Order => {
    OrderID :: STRING NOT NULL,
    OrderDate :: ZONED DATETIME NOT NULL,
    RequiredDate :: ZONED DATETIME NOT NULL
     }) REQUIRE (o.OrderID) IS KEY,

(po:PurchaseOrder => {
    PONumber :: STRING NOT NULL,
    PODate :: ZONED DATETIME
     }) REQUIRE (po.PONumber) IS KEY,

(rfq:RFQ => {
    RFQNumber :: STRING NOT NULL,
    RFQDate :: ZONED DATETIME,
    RFQComments :: STRING
     }) REQUIRE (rfq.RFQNumber) IS KEY,

// No identifying property -- shared shape for Supplier, Customer,
// Employee (via Person), and Order shipment addresses.
(:Address => {
    Address :: STRING,
    City :: STRING,
    Region :: STRING,
    PostalCode :: STRING,
    Country :: STRING
     }),

// No identifying property. Fax optional -- Supplier-derived Contacts
// have it (from CSV), Customer-derived ones don't.
(:Contact => {
    ContactName :: STRING,
    ContactTitle :: STRING,
    Phone :: STRING,
    Fax :: STRING,
    Email :: STRING
     }),

(:Notes => {
    Notes :: STRING
     }),

// No identifying property. See caveat 2 -- ShippedDate is NOT NULL
// via a sentinel date for never-shipped Orders; Freight is now
// consistently converted to FLOAT at import.
(:ShipInfo => {
    ShipName :: STRING,
    ShippedDate :: ZONED DATETIME NOT NULL,
    Freight :: FLOAT NOT NULL,
    ShippmentID :: STRING
     }),

// Isotope nodes -- see the "Read-Only Nodes" exceptions in the main
// script. No identifying property; UnitsInStock/UnitsOnOrder/
// StockThreshold are the three properties in this model updated in
// place via SET rather than superseded by a relationship.
(:InventoryLevel => {
    UnitsInStock :: INTEGER NOT NULL,
    LastUpdate :: ZONED DATETIME NOT NULL
     }),

(:OrderLevel => {
    UnitsOnOrder :: INTEGER NOT NULL,
    LastUpdate :: ZONED DATETIME NOT NULL
     }),

(:ReorderLevel => {
    StockThreshold :: INTEGER NOT NULL,
    LastUpdate :: ZONED DATETIME NOT NULL
     }),

// Title is the identifying property for every RolE, from the original
// CSV-imported Northwind titles through the new procurement roles.
// ApprovalBase/ApprovalLimit only exist on Level1/2/3Approver.
(r:RolE => {
    Title :: STRING NOT NULL,
    Description :: STRING,
    Rules :: STRING,
    ApprovalBase :: FLOAT,
    ApprovalLimit :: FLOAT
     }) REQUIRE (r.Title) IS KEY,


// v2.3.2: immutable audit record of every L1/L2/L3 approval-band change, created by the
// import script's **Approval Policy Change** command. Never updated, never deleted.
(pc:PolicyChange => {
    PolicyChangeID :: STRING NOT NULL,
    Date :: ZONED DATETIME NOT NULL,
    Justification :: STRING,
    L1LimitBefore :: FLOAT NOT NULL,
    L2LimitBefore :: FLOAT NOT NULL,
    L3LimitBefore :: FLOAT NOT NULL,
    L1LimitAfter :: FLOAT NOT NULL,
    L2LimitAfter :: FLOAT NOT NULL,
    L3LimitAfter :: FLOAT NOT NULL
     }) REQUIRE (pc.PolicyChangeID) IS KEY,


// *******   Collection (Hub) Node Definitions   *******
// All singleton collections below are keyed on Name (or Status for the
// Product/Order state hubs, matching the original Northwind convention).


(c1:CategorieS => { Name :: STRING NOT NULL }) REQUIRE (c1.Name) IS KEY,
(sh1:ShipperS => { Name :: STRING NOT NULL }) REQUIRE (sh1.Name) IS KEY,
(cu1:CustomerS => { Name :: STRING NOT NULL }) REQUIRE (cu1.Name) IS KEY,
(r1:RoleS => { Name :: STRING NOT NULL }) REQUIRE (r1.Name) IS KEY,
(e1:EmployeeDirectorY => { Name :: STRING NOT NULL }) REQUIRE (e1.Name) IS KEY,

(p1:ProductStatusDiscontinueD => { Status :: STRING NOT NULL }) REQUIRE (p1.Status) IS KEY,
(p2:ProductStatusAvailablE => { Status :: STRING NOT NULL }) REQUIRE (p2.Status) IS KEY,

(o1:OrderStatusOpeN => { Status :: STRING NOT NULL }) REQUIRE (o1.Status) IS KEY,
(o2:OrderStatusFulfilleD => { Status :: STRING NOT NULL }) REQUIRE (o2.Status) IS KEY,
(o3:OrderStatusCanceleD => { Status :: STRING NOT NULL }) REQUIRE (o3.Status) IS KEY,
(o4:OrderS => { Name :: STRING NOT NULL }) REQUIRE (o4.Name) IS KEY,

(s1:SupplierS => { Name :: STRING NOT NULL }) REQUIRE (s1.Name) IS KEY,
(p3:PendingSupplierS => { Name :: STRING NOT NULL }) REQUIRE (p3.Name) IS KEY,
(a1:ApprovedSupplierS => { Name :: STRING NOT NULL }) REQUIRE (a1.Name) IS KEY,
(r2:RejectedSupplierS => { Name :: STRING NOT NULL }) REQUIRE (r2.Name) IS KEY,

(p4:PoS => { Name :: STRING NOT NULL }) REQUIRE (p4.Name) IS KEY,
(n1:NewPoS => { Name :: STRING NOT NULL }) REQUIRE (n1.Name) IS KEY,
(a2:ApprovedPoS => { Name :: STRING NOT NULL }) REQUIRE (a2.Name) IS KEY,
(r3:RejectedPoS => { Name :: STRING NOT NULL }) REQUIRE (r3.Name) IS KEY,
(s2:SubmittedPoS => { Name :: STRING NOT NULL }) REQUIRE (s2.Name) IS KEY,
(c2:ClosedPoS => { Name :: STRING NOT NULL }) REQUIRE (c2.Name) IS KEY,
(x1:CancelledPoS => { Name :: STRING NOT NULL }) REQUIRE (x1.Name) IS KEY,     // v2.3.3
(x2:PriorityPoS => { Name :: STRING NOT NULL }) REQUIRE (x2.Name) IS KEY,      // v2.3.4

// Name property not Key/Unique -- these are not singletons, one instance per Supplier or PurchaseOrder.
(:SupplierNewPoS => { Name :: STRING NOT NULL }),
(:SupplierOpenPoS => { Name :: STRING NOT NULL }),
(:SupplierClosedPoS => { Name :: STRING NOT NULL }),
(:PoNewRFQ => { Name :: STRING NOT NULL }),
(:PoRejectedRFQ => { Name :: STRING NOT NULL }),


// *******   Relationship Definitions   *******

// Product / Category / Supplier
  (:ProductCategorY)-[:IS_PRODUCT_CATEGORY_OF => {}]->(:Product),
  (:CategorieS)-[:HAS_CATEGORY => {}]->(:ProductCategorY),
  (:ShipperS)-[:IS_SHIPPER => {}]->(:Shipper),
  (:CustomerS)-[:IS_CUSTOMER => {}]->(:Customer),
  (:Product)-[:HAS_REORDER_LEVEL => {}]->(:ReorderLevel),
  (:Product)-[:HAS_SUPPLY_ORDER => {}]->(:OrderLevel),
  (:Product)-[:HAS_INVENTORY_LEVEL => {}]->(:InventoryLevel),
  (:ProductStatusDiscontinueD)-[:IS_DISCONTINUED_PRODUCT => {}]->(:Product),
  (:ProductStatusAvailablE)-[:IS_AVAILABLE_PRODUCT => {}]->(:Product),
  (:Product)-[:HAS_PRODUCT_SUPPLIER => {}]->(:Supplier),
  (:Supplier)-[:SUPPLIES => {}]->(:Product),
  (:Supplier)-[:HAS_SUPPLIER_ADDRESS => {}]->(:Address),
  (:Supplier)-[:HAS_SUPPLIER_CONTACT => {}]->(:Contact),

// Customer
  (:Customer)-[:HAS_CUSTOMER_ADDRESS => {}]->(:Address),
  (:Customer)-[:HAS_CUSTOMER_CONTACT => {}]->(:Contact),

// Roles / Employees
  (:RoleS)-[:HAS_ROLE_TITLE => {}]->(:RolE),
  (:RolE)-[:IS_ACTIVE_ROLE => {StartDate :: ZONED DATETIME NOT NULL}]->(:Employee),
  (:RolE)-[:WAS_PAST_ROLE => {StartDate :: ZONED DATETIME NOT NULL, EndDate :: ZONED DATETIME NOT NULL, Comment :: STRING NOT NULL}]->(:Employee),
  (:Employee)-[:HAS_PERSON => {}]->(:Person),
  (:Person)-[:HAS_HOME_ADDRESS => {}]->(:Address),
  (:Employee)-[:HAS_EMPLOYEE_NOTES => {}]->(:Notes),
  (:Employee)-[:REPORTS_TO => {}]->(:Employee),
  (:Territory)-[:HAS_EMPLOYEE => {}]->(:Employee),
  (:Regions)-[:HAS_TERRITORY => {}]->(:Territory),
  (:EmployeeDirectorY)-[:HAS_ACTIVE_EMPLOYEE => {StartDate :: ZONED DATETIME NOT NULL}]->(:Employee),

// Supplier state
  (:SupplierS)-[:HAS_SUPPLIER_PENDING_STATE => {}]->(:PendingSupplierS),
  (:SupplierS)-[:HAS_SUPPLIER_APPROVED_STATE => {}]->(:ApprovedSupplierS),
  (:SupplierS)-[:HAS_SUPPLIER_REJECTED_STATE => {}]->(:RejectedSupplierS),
  (:PendingSupplierS)-[:IS_SUPPLIER_PENDING_STATE => {}]->(:Supplier),
  (:ApprovedSupplierS)-[:IS_SUPPLIER_APPROVED_STATE => {}]->(:Supplier),
  (:RejectedSupplierS)-[:IS_SUPPLIER_REJECTED_STATE => {}]->(:Supplier),

// Order
  (:Order)-[:HAS_ORDER_CUSTOMER => {}]->(:Customer),
  (:Order)-[:HAS_SHIPMENT_INFO => {}]->(:ShipInfo),
  (:ShipInfo)-[:HAS_SHIPPER => {}]->(:Shipper),
  (:ShipInfo)-[:HAS_SHIPMENT_ADDRESS => {}]->(:Address),
  (:Order)-[:SOLD_BY => {}]->(:Employee),
  (:Order)-[:HAS_ORDER_PRODUCT => {Quantity :: INTEGER NOT NULL, UnitPrice :: FLOAT NOT NULL, Discount :: FLOAT NOT NULL}]->(:Product),
  (:OrderStatusFulfilleD)-[:IS_FULFILLED_ORDER_STATE => {FulfillDate :: ZONED DATETIME NOT NULL}]->(:Order),
  (:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE => {}]->(:Order),
  (:Order)-[:HAS_WAREHOUSE_FULFILLMENT => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  // Three distinct relationship types, one per subset, matching the
  // PoS/SupplierS convention -- sidesteps the untested question of
  // whether GRAPH TYPE permits multiple declarations of one relationship
  // type with different targets.
  (:OrderS)-[:HAS_OPEN_ORDER_STATUS => {}]->(:OrderStatusOpeN),
  (:OrderS)-[:HAS_FULFILLED_ORDER_STATUS => {}]->(:OrderStatusFulfilleD),
  (:OrderS)-[:HAS_CANCELED_ORDER_STATUS => {}]->(:OrderStatusCanceleD),

// PurchaseOrder / PO state
  (:PoS)-[:HAS_NEW_PO_STATE => {}]->(:NewPoS),
  (:PoS)-[:HAS_APPROVED_PO_STATE => {}]->(:ApprovedPoS),
  (:PoS)-[:HAS_REJECTED_PO_STATE => {}]->(:RejectedPoS),
  (:PoS)-[:HAS_SUBMITTED_PO_STATE => {}]->(:SubmittedPoS),
  (:PoS)-[:HAS_CLOSED_PO_STATE => {}]->(:ClosedPoS),
  (:PoS)-[:HAS_CANCELLED_PO_STATE => {}]->(:CancelledPoS),
  (:PoS)-[:HAS_PRIORITY_PO_STATE => {}]->(:PriorityPoS),
  (:PriorityPoS)-[:IS_PRIORITY_PO_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:PurchaseOrder),
  (:CancelledPoS)-[:IS_CANCELLED_PO_STATE => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING}]->(:PurchaseOrder),
  (:ClosedPoS)-[:IS_CLOSED_PO_STATE => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING}]->(:PurchaseOrder),
  (:NewPoS)-[:IS_NEW_PO_STATE => {}]->(:PurchaseOrder),
  (:ApprovedPoS)-[:IS_APPROVED_PO_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:PurchaseOrder),
  (:RejectedPoS)-[:IS_REJECTED_PO_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:PurchaseOrder),
  (:SubmittedPoS)-[:IS_SUBMITTED_PO_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:PurchaseOrder),
  (:PurchaseOrder)-[:PO_FOR_SUPPLIER => {}]->(:Supplier),
  (:PurchaseOrder)-[:PO_CREATED_BY => {Date :: ZONED DATETIME, Justification :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:PRIORITY_FOR => {Date :: ZONED DATETIME NOT NULL, Source :: STRING}]->(:Order),
  (:PurchaseOrder)-[:PO_CANCELLED_BY => {Date :: ZONED DATETIME NOT NULL, Justification :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_PO_ITEM => {POqt :: INTEGER NOT NULL, POPriceDiscount :: FLOAT NOT NULL, RecommendedQt :: INTEGER}]->(:Product),
  (:PurchaseOrder)-[:HAS_PREVIOUS_PO => {Resubmission_Justification :: STRING, Date :: ZONED DATETIME, Source :: STRING}]->(:PurchaseOrder),
  (:PurchaseOrder)-[:HAS_BUYER_PO_APPROVAL => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_L1_PO_APPROVAL => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_L1_PO_REJECTION => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_L2_PO_APPROVAL => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_L2_PO_REJECTION => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_L3_PO_APPROVAL => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_L3_PO_REJECTION => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_WAREHOUSE_DELIVERY => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_FINANCE_PAYMENT => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),

// Supplier-side PO state
  (:Supplier)-[:HAS_SUPPLIER_NEW_PENDING_POS => {}]->(:SupplierNewPoS),
  (:Supplier)-[:HAS_SUPPLIER_OPEN_POS => {}]->(:SupplierOpenPoS),
  (:Supplier)-[:HAS_SUPPLIER_CLOSED_POS => {}]->(:SupplierClosedPoS),
  (:SupplierNewPoS)-[:IS_SUPPLIER_NEW_PO_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:PurchaseOrder),
  (:SupplierOpenPoS)-[:IS_SUPPLIER_OPEN_PO_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:PurchaseOrder),
  (:SupplierClosedPoS)-[:HAS_SUPPLIER_CLOSED_PO_STATE => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING}]->(:PurchaseOrder),

// RFQ
  (:PurchaseOrder)-[:HAS_SUPPLIER_NEW_RFQ => {}]->(:PoNewRFQ),
  (:PurchaseOrder)-[:HAS_SUPPLIER_REJECTED_RFQ => {}]->(:PoRejectedRFQ),
  (:PoNewRFQ)-[:IS_SUPPLIER_NEW_RFQ => {}]->(:RFQ),
  (:PoRejectedRFQ)-[:IS_SUPPLIER_REJECTED_RFQ_STATE => {Date :: ZONED DATETIME NOT NULL}]->(:RFQ),
  (:RFQ)-[:IS_RFQ_FOR_PO => {}]->(:PurchaseOrder),
  (:RFQ)-[:RFQ_FROM_SUPPLIER => {}]->(:Supplier),
  (:RFQ)-[:HAS_RFQ_ITEM => {RFQqt :: INTEGER NOT NULL, RFQcost :: FLOAT NOT NULL}]->(:Product),
  (:RFQ)-[:HAS_PREVIOUS_RFQ => {Justification :: STRING}]->(:RFQ),
  (:RFQ)-[:HAS_BUYER_RFQ_APPROVAL => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:RFQ)-[:HAS_BUYER_RFQ_REJECTION => {Date :: ZONED DATETIME NOT NULL, Comment :: STRING, Source :: STRING}]->(:Employee),
  (:PurchaseOrder)-[:HAS_APPROVED_RFQ => {Date :: ZONED DATETIME NOT NULL}]->(:RFQ),

// Approval policy audit (v2.3.2)
  (:PolicyChange)-[:REQUESTED_BY => {}]->(:Employee),
  (:PolicyChange)-[:CHANGED_ROLE => {}]->(:RolE),

// Recommendation Engine -- an optional add-on context layer per the main
// script's own framing ("does not affect the core model... can be added
// as a new layer of context/semantics/knowledge"). RATED and SIMILARITY
// introduce no new node types, only relationships between existing
// Customer/Product entities.
  (:Customer)-[:RATED => {Rating :: FLOAT NOT NULL}]->(:Product),
  (:Customer)-[:SIMILARITY => {Similarity :: FLOAT NOT NULL}]->(:Customer)

}
