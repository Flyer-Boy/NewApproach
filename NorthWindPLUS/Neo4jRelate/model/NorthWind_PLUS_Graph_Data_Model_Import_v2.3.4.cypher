// -- NorthWind PLUS Graph Data Model Import v2.3.4 Neo4j Aura --//

// v2.3.4 -- Priority Purchase Orders, to free Customer Orders stuck in the fulfillment queue:
//   1. New state PriorityPoS (HAS_PRIORITY_PO_STATE, IS_PRIORITY_PO_STATE): a PO raised for stuck Customer Orders waits there for Level 3, which
//      approves it directly, whatever its cost (no L1 or L2 step). In the simulation, L3 always approves a priority PO.
//   2. New PRIORITY_FOR relationship (Date, Source) from the PO to each stuck Customer Order it was raised to free. It stays after approval, so the
//      later steps know the PO is a priority one: it goes first in every queue (Supplier submission, RFQ, Buyer approval, Warehouse, Finance), and
//      its RFQ is never rejected.
//   3. The governed "Create a Purchase Order for stuck customer orders" writes into PriorityPoS and links the stuck orders with PRIORITY_FOR.
//   4. Every query that counts stock already on its way (new, approved, submitted POs) also counts priority POs.
//   5. New read query: Priority POs, with their state and whether the orders they were raised for have shipped. The "more than one active state"
//      check now counts the Priority and Cancelled states too (a cancelled PO used to be flagged as having none).
//   To upgrade an existing v2.3.3 database, run NorthWind_PLUS_v2.3.4_Upgrade_from_v2.3.3.cypher.

// v2.3.3 -- the first simulation jobs move from the Python loops to people working with AI agents, with a full audit trail:
//   1. PO_CREATED_BY now records Date, Justification and Source; HAS_PO_ITEM records RecommendedQt (what an agent proposed) next to POqt (what was
//      ordered); HAS_PREVIOUS_PO records Date and Source.
//   2. Source ("simulation" | "agent") on every decision relationship: L1/L2/L3 approvals and rejections, Buyer PO and RFQ decisions, warehouse delivery
//      and fulfillment, finance payment. This script and the Python loops write "simulation"; a person writes "agent" (AI agent) or "ui" (web UI).
//   3. New state CancelledPoS (HAS_CANCELLED_PO_STATE, IS_CANCELLED_PO_STATE) and PO_CANCELLED_BY: a rejected PO the Procurement Assistant decides not to
//      resubmit moves there with a reason, instead of waiting in RejectedPoS forever.
//   4. The approval bands are contiguous: each level approves ApprovalBase < cost <= ApprovalLimit, and each level's ApprovalBase equals the previous
//      level's ApprovalLimit (5000.00 and 12500.00, no longer 5000.01 and 12500.01). Before, a cost exactly on a limit, or inside the 0.01 gap between
//      levels, matched no approval action.
//   5. New **Procurement Assistant** section (queries part): restock and resubmission recommendations, and the governed create / resubmit / cancel
//      commands the relate AI agent uses. The po-creation loop is stopped and the po-vetting loop runs with --no-resubmit.
//   All new properties are optional. To upgrade an existing v2.3.2 database, run NorthWind_PLUS_v2.3.3_Upgrade_from_v2.3.2.cypher.

// v2.3.2 -- model addition for the relate AI agent POC (governed approval-policy changes), plus query fixes:
//   1. New RolE "ProcurementPolicyAdmin" and one Employee holding it (Olivia Bennett, EmployeeID "25"). Only this role may change the
//      L1/L2/L3 PO approval bands. The relate AI agent checks this role in the Graph before changing the bands on a user's behalf.
//   2. New PolicyChange node, with REQUESTED_BY (to the Employee) and CHANGED_ROLE (to each RolE) relationships: an immutable, timestamped audit
//      record of every approval-band change (Never Delete Nodes). Declared in the GRAPH TYPE and RDF files (now v2.3.3).
//   3. New **Approval Policy Change** section (in the queries part, to run while the loops run): a read-only preview, the governed band-change
//      command (parameterized) and a policy history query.
//   4. Query fix: the "last 1 hour" profit query filtered IS_FULFILLED_ORDER_STATE on r2.Date, but that relationship only has FulfillDate,
//      so Units Sold and Revenue always came back empty. Now r2.FulfillDate.
//   5. Query fix: "Open Orders that can be fulfilled" grouped by Order line instead of by Order (count(details) was always 1), so it returned
//      individual lines with stock rather than Orders where every line has stock. Now grouped by Order.
//   6. New data-quality check: the approval bands must be contiguous -- a gap between levels leaves POs stuck in NewPoS forever.
//   To upgrade an existing v2.3.1 database without re-importing, run NorthWind_PLUS_v2.3.2_Upgrade_from_v2.3.1.cypher instead.

// v2.3.1 -- bug fixes to v2.3 (no model changes):
//   1. PO vetting cost was counted twice. The vetting queries matched (i:Product)-[]-(s:Supplier), an undirected pattern that hits BOTH
//      (Product)-[:HAS_PRODUCT_SUPPLIER]->(Supplier) and (Supplier)-[:SUPPLIES]->(Product), so every PO item appeared twice and SUM(POCost)
//      doubled. POs were therefore compared against the L1/L2/L3 approval limits at twice their real cost. Now (i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier).
//   2. Warehouse receiving could add stock twice and could half-receive a PO. It matched every Warehouse Clerk (there are two) together with the
//      PO lines, so each line could appear once per clerk and its quantity was added to UnitsInStock (and removed from UnitsOnOrder) twice.
//      And LIMIT 5 counted PO lines, not POs, so a PO's last lines could be cut off; the PO still got HAS_WAREHOUSE_DELIVERY and those lines
//      were never received. Now one clerk is picked first, then 5 whole POs, then all their lines.

// If you find yourself filtering on a Node property that represents state, context, or an entity's relevance to something else, that's a sign the model needs a relationship instead, 
// as it was most likely built with a table mentality.
// This is what this model intends to achieve, by using a Graph mentality to rebuild a well known model that once was a reference for a Relational Database model.  


// This v2 introduces changes of truly *ontological* proportions.
// Previously, I used a single generic relationship type [:HAS] for all elements belonging to a collection ("Hub Nodes" that aggregate nodes of a given Label
// based on their State or Context), mainly to preserve UI reusability.
// To maintain some level of Ontology, I added a property called RelType to the relationship/edge to indicate its intended ontological meaning.
// This was a conscious trade-off: it kept the UI simple, but it negatively affected edge indexing and would eventually impact performance at scale.
// In v2, I removed the common [:HAS] relationship type entirely and adopted proper ontology-specific relationship types. This restores semantic clarity
// and improves indexing behavior for large-scale graphs.
// For UI reusability, I will rely on the naming convention I use to distinguish Nodes from Collection Nodes (Pascal with ending capital letter).

// I will stick to the key principles:

// **Proper Noun Nodes:**

//    Nodes should only store properties that define the uniqueness of the entity (the "Thing") they represent. 
//    Any property that represents a state or an entity’s contextual relevance to another entity should be modeled as a relationship, not a property of the entity. This makes the model semantically explicit.
//    Nothing is hidden inside entity properties. You (and AI) can understand and reason on the entire model at any state without reading its properties. 

// **Never Delete Nodes:**

//    Nodes are never deleted, ensuring full traceability of all entities over time. Time flows in one direction. What is done cannot be undone. 
//    If the model is a faithful representation of the real world, this principle should be respected. In this model, entities are archived and timestamped so they can be looked up later.    

// **Read-Only Nodes:**

//    Once created, node properties should remain unchanged. The SET command is strictly reserved for value corrections or certain edge cases/exceptions, but not the norm. 
//    This approach significantly simplifies transaction concurrency and consistency management, which is a major differentiator from traditional RDBMS models, where property updates are common and often introduce complexity.
//    If your domain model requires/demands constant property updates across multiple entities (e.g., ledger systems), you might stick to the traditional RDBMS/table-based architecture rather than the one being proposed here.   

// **Relationships Drive the System (workflow):**

//    The system relies on creating new nodes and then creating/deleting their relationships according to the model workflow rules/state changes. 
//    This might sound odd at first, but think of it…this is how everything you know, from the micro to macro universe, including yourself, works. 
//    There are 118 stable elements in the periodic table (that we know of) that create everything we know just by altering their relationships. 
//    Not by changing their properties, except for isotopes (the edge cases I mention earlier, the exceptions but not the norm). Nature is showing us the way. 
//    This is biomimicry applied to software architecture.  

//  **Lean Nodes:**

//    Outgoing relationships are minimized. For one-to-many connections, we use some nodes as Collections. 
//    Collections can represent domain States as well as Context (i.e, virtual aggregation). While relational algebra relies on implicit set operations (Union, Intersection, Difference, Cartesian product), 
//    I will use explicit ones (Superset, Subset, Element of), aligning with how nature and humans intuitively organize reality into sets. This aligns the Graph with the domain expert mental model.
//    While this introduces an additional traversal cost, the structure scales better as the database grows.
//    There are deeper considerations behind this, involving how the Graph is stored (how Node properties and its adjacency table are stored) and the implications for indexing, query optimization, and performance, 
//    as well as Node digital rights management (DRM) considerations. Still, I won’t go down that rabbit hole here. However, they are highly relevant and taken into consideration. 
//
//    I’m aware that current Graph Databases are not fully optimized for this approach I am suggesting, but I trust they will at some point. I witnessed and worked with the first RDBMS and saw how they evolved in the past decades; 
//    Graph Databases will too.

// ------------------------------------------------------------------------------------ //

// This script will create the NorthWind Graph Data Model in Neo4j
// It will load data from CSV files and create Nodes, Relationships, Indexes, and Constraints    
// Use the CSV provided in the import folder (https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/), as they have been fixed. 
// The original NorthWind CSV files (https://github.com/neo4j-graph-examples/northwind) have some issues with commas in the data fields, mainly in the Address fields (for Brazil, France, and Belgium) and some Description fields (Notes).
// These issues can cause problems during import, resulting in misplaced fields and compromising data integrity.

// Here we go!!

//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//                                                                    ** Quick Run Instructions: **
// Copy this script from line 121 to 1200. Paste it into the Neo4j Aura Query console. Execute and wait. Optionally, you can run the Recommendation Engine - Lines 1300 through 1363.
// Follow the instructions from line 1208 to 1298 to run the Python simulation loops.  Run the Queries on line 1369 onwards as the Python loops run. Enjoy!! 
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Let's clear all Nodes and Relationships before we start. 
MATCH (n) DETACH DELETE n;

// Let's clear all Indexes and Constraints before we start.
   CALL apoc.schema.assert({}, {});

//-- Loading Data from CSV files --//
// We start by importing the Product Categories 
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/categories.csv" AS row
MERGE (n:ProductCategorY {CategoryID:row.CategoryID, CategoryName:row.CategoryName, Description:row.Description}); 

// Let's create the Product availability Status as Collections where we will connect the products later and the SuperSet CategorieS
CREATE (:CategorieS {Name: "CategorieS"});
// We will create the Product Status Collections and connect the Products to them based on their Discontinued property.
CREATE (:ProductStatusDiscontinueD {Status: "Discontinued"}); 
// We will create the Product Status Collections and connect the Products to them based on their Discontinued property.
CREATE (:ProductStatusAvailablE {Status: "Available"}); 

// We import the Suppliers
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/suppliers.csv" AS row
MERGE (n:Supplier {SupplierID:row.SupplierID, CompanyName:row.CompanyName, ContactName:row.ContactName, ContactTitle:row.ContactTitle, Address:row.Address, City:row.City, Region:row.Region, PostalCode:row.PostalCode, Country:row.Country, Phone:row.Phone, Fax:row.Fax, HomePage:"https://www." + replace(replace(replace(row.CompanyName," ",""),"'",""),".","") + ".com"});

// We do our first Graph normalization extracting the Address and Contact from the Supplier and placing them in different Nodes with a proper relationship
MATCH (n:Supplier)
CREATE (a:Address {Address:n.Address, City:n.City, Region:n.Region, PostalCode:n.PostalCode, Country:n.Country})
CREATE (c:Contact {ContactName:n.ContactName, ContactTitle:n.ContactTitle, Phone:n.Phone, Fax:n.Fax, Email: replace(n.ContactName, " ", ".") +"@" + replace(replace(replace(n.CompanyName," ",""),"'",""),".","") + ".com"})
CREATE (n)-[:HAS_SUPPLIER_ADDRESS]->(a)
CREATE (n)-[:HAS_SUPPLIER_CONTACT]->(c);


// We import the Product and as we import we normalize it so the Product only keeps the Properties that define the Product 

// **Read-Only Nodes note:**

//    Once created, node properties should remain unchanged. The SET command is strictly reserved for value corrections or certain edge cases/exceptions, but not the norm. 
//    This approach significantly simplifies transaction concurrency and consistency management, which is a major differentiator from traditional RDBMS models, where property updates are common and often introduce complexity.
//    If your domain model requires/demands constant property updates across multiple entities (e.g., ledger systems), you might stick to the traditional RDBMS/table-based architecture rather than the one being proposed here.   
//    This model has three deliberate exceptions to this rule -- InventoryLevel.UnitsInStock, OrderLevel.UnitsOnOrder and ReorderLevel.StockThreshold -- explained where they occur below.
//    Therefore, we will place the reorder level, supply order level and Inventory level in separate Nodes. 
//    We will keep the Price though, for simplicity. In an ideal model we should place it in a separate Node as the Price is not part of the Product Identity but an attribute that might change over time. 

//    We will connect the Product to its respective Product Category
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/products.csv" AS row
MERGE (n:Product {ProductID:row.ProductID, ProductName:row.ProductName, UnitPrice:toFloat(row.UnitPrice), ReorderLevel:toInteger(row.ReorderLevel), QuantityPerUnit:row.QuantityPerUnit, Discontinued:toInteger(row.Discontinued), SupplierID:row.SupplierID})
CREATE (i:InventoryLevel {UnitsInStock:toInteger(row.UnitsInStock), LastUpdate: datetime()})             // Here is the InventoryLevel.UnitsInStock as a separate Node, as it is a state that will change over time.
CREATE (reorder:ReorderLevel {StockThreshold:toInteger(row.UnitsInStock) + 10, LastUpdate: datetime()})  // Here is the ReorderLevel.StockThreshold as a separate Node. The StockThreshold is intentionally set to the UnitsInStock + 10 for this Demo. This number will allow the script to generate more PO's later and subsequently more RFQ's in the process creating a richer dataset for us to play with 
CREATE (n)-[:HAS_REORDER_LEVEL]->(reorder)
CREATE (n)-[:HAS_SUPPLY_ORDER]->(onorder:OrderLevel {UnitsOnOrder: 0, LastUpdate: datetime()})           // Here is the OrderLevel.UnitsOnOrder as a separate Node, as it is a state that will change over time.
CREATE (n)-[:HAS_INVENTORY_LEVEL]->(i)
WITH n, row
MATCH (c:ProductCategorY) WHERE c.CategoryID = row.CategoryID
MERGE (c)-[:IS_PRODUCT_CATEGORY_OF]->(n);

// We will normalize the Discontinued products by connecting them to the respective collection
MATCH (d:ProductStatusDiscontinueD {Status: "Discontinued"}), (n:Product)
WHERE n.Discontinued = 1
MERGE (d)-[:IS_DISCONTINUED_PRODUCT]->(n);

// We will normalize the Available products by connecting them to the respective collection
MATCH (a:ProductStatusAvailablE {Status: "Available"}), (n:Product)
WHERE n.Discontinued = 0 
MERGE (a)-[:IS_AVAILABLE_PRODUCT]->(n);

// Remove the Productr properties that were normalized
MATCH (n:Product)
REMOVE n.Discontinued, n.ReorderLevel;

// Connect the Product to the respective supplier 
MATCH (s:Supplier), (p:Product)
WHERE s.SupplierID = p.SupplierID 
MERGE (p)-[:HAS_PRODUCT_SUPPLIER]->(s)
MERGE (s)-[:SUPPLIES]->(p);

// Remove the SupplierID from Product 
MATCH (n:Product)
REMOVE n.SupplierID;

// We will remove the Supplier properties that were normalized
MATCH (s:Supplier)
REMOVE s.ContactName, s.ContactTitle, s.Address, s.City, s.Region, s.PostalCode, s.Country, s.Phone, s.Fax;

// We will connect the Product Category to the CategorieS Superset Collection
MATCH (k:CategorieS {Name: "CategorieS"}), (c:ProductCategorY)
MERGE (k)-[:HAS_CATEGORY]->(c);

// We will import the Customers into the Graph and normalize them by creating an Address Node and a Contact Node and connecting them to the Customer Node.
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/customers.csv" AS row
MERGE (n:Customer {CustomerID:row.CustomerID})
SET n += row;

// We will create the CustomerS Superset Collection and the subset Customer Collection Nodes
CREATE (c:CustomerS {Name:"CustomerS"});

// We will connect the Customer to the respective CustomerS Superset Collection
MATCH (c:CustomerS {Name:"CustomerS"}), (o:Customer)
CREATE (c)-[:IS_CUSTOMER]->(o);

//  We will normalize the Customers by creating an Address Node and a Contact Node and connecting them to the Customer Node.
MATCH (n:Customer)
CREATE (a:Address {Address:n.Address, City:n.City, Region:n.Region, PostalCode:n.PostalCode, Country:n.Country})
CREATE (c:Contact {ContactName:n.ContactName, ContactTitle:n.ContactTitle, Phone:n.Phone, Fax:n.Fax, Email: replace(n.ContactName, " ", ".") +"@" + replace(replace(replace(n.CompanyName," ",""),"'",""),".","") + ".com"})
CREATE (n)-[:HAS_CUSTOMER_ADDRESS]->(a) 
CREATE (n)-[:HAS_CUSTOMER_CONTACT]->(c);

// Remove the Customer properties that were normalized
MATCH (n:Customer)
REMOVE n.Address, n.City, n.Region, n.PostalCode, n.Country, n.ContactName, n.ContactTitle, n.Phone, n.Fax; 

// We will create the RoleS Superset Collection and the subset RolE Collection Nodes
CREATE (:RoleS {Name: "RoleS"});

// We will normalize the Employees by creating a Role Node and connecting it to the Employee Node.
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/employees.csv" AS row
MERGE (l:RolE {Title:row.Title}) 
WITH l
MATCH (r:RoleS)
MERGE (r)-[:HAS_ROLE_TITLE]->(l);

// We will normalize the Employees by creating a Person Node and an Address Node and connecting them to the Employee Node.
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/employees.csv" AS row
MERGE (n:Employee {EmployeeID:row.EmployeeID, Email: row.FirstName + "." + row.LastName + "@northwind.com"}) 
SET n += row
WITH n, row 
MATCH (l:RolE {Title: n.Title})
CREATE (a:Address {Address:n.Address, City:n.City, Region:n.Region, PostalCode:n.PostalCode, Country:n.Country})
CREATE (c:Person {FirstName:row.FirstName, LastName: row.LastName, TitleOfCourtesy: row.TitleOfCourtesy, BirthDate: row.BirthDate, PersonalPhone:n.HomePhone, PersonalEmail: row.FirstName + "." + row.LastName + "@outlook.com"})
CREATE (o:Notes {Notes:n.Notes})
MERGE (l)-[:IS_ACTIVE_ROLE {StartDate: datetime()}]->(n)
CREATE (n)-[:HAS_PERSON]->(c)
CREATE (c)-[:HAS_HOME_ADDRESS]->(a)
CREATE (n)-[:HAS_EMPLOYEE_NOTES]->(o);

// We will normalize the Employee's ReportsTo by creating a relationship between the Employee and the Employee that they report to.
MATCH (n:Employee)
WHERE n.ReportsTo IS NOT NULL
MATCH (m:Employee)
WHERE n.ReportsTo = m.EmployeeID 
MERGE (n)-[:REPORTS_TO]->(m);

// Remove the Employee properties that were normalized
MATCH (n:Employee)
REMOVE n.FirstName, n.LastName, n.TitleOfCourtesy, n.BirthDate, n.Address, n.City, n.Region, n.PostalCode, n.Country, n.HomePhone, n.Fax, n.Notes, n.Photo, n.ReportsTo, n.Title; 

// We will normalize the Territories by creating a Territory Node and connecting it to the respective Employee
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/territories.csv" AS row
MERGE (n:Territory {TerritoryID:row.TerritoryID})
SET n += row;

// We will normalize the Territories by connecting them to the respective Employee
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/regions.csv" AS row
MERGE (n:Regions {RegionID:row.RegionID})
SET n += row;

// We will normalize the Employee Territories by connecting them to the respective Employee and Territory
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/employee-territories.csv" AS row
MATCH (e:Employee), (t:Territory)
WHERE e.EmployeeID = row.EmployeeID AND t.TerritoryID = row.TerritoryID
MERGE (t)-[:HAS_EMPLOYEE]->(e);

// We will normalize the Territories by connecting them to the respective Region
MATCH (t:Territory), (r:Regions)
WHERE t.RegionID = r.RegionID
MERGE (r)-[:HAS_TERRITORY]->(t);

// Remove the Territory properties that were normalized
MATCH (t:Territory) REMOVE t.RegionID;

// We will import the Shippers into the Graph
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/shippers.csv" AS row
MERGE (n:Shipper {ShipperID:row.ShipperID, CompanyName:row.CompanyName, Phone:row.Phone});

// We will create the ShipperS Superset Collection and the subset Shipper Collection Nodes
CREATE (c:ShipperS {Name:"ShipperS"});
MATCH (c:ShipperS {Name:"ShipperS"}), (o:Shipper)
CREATE (c)-[:IS_SHIPPER]->(o);


// We will import the Orders into a temporary Node OrderTmp and then we will normalize the OrderDate, RequiredDate and ShippedDate to proper datetime format.
// We will not have the OrderTmp Node declared on the GRAPH TYPE constraint as it is a temporary node only used during the import process.
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/orders.csv" AS row
MERGE (n:OrderTmp {OrderID:row.OrderID})
SET n += row;

// We will normalize the OrderDate, RequiredDate to proper datetime format.
MATCH (o:OrderTmp) 
SET o.OrderDate = datetime(left(o.OrderDate, 10)+"T"+right(o.OrderDate, 12)), 
o.RequiredDate = datetime(left(o.RequiredDate, 10)+"T"+right(o.RequiredDate, 12)),
o.ShippedDate =  datetime(left(o.ShippedDate, 10)+"T"+right(o.ShippedDate, 12)),
o.Freight = toFloat(o.Freight);
// We did a tweak on the ShippedDate to set it to 9999-12-31 for all Orders that have not been shipped yet.
// This will allow us to easily identify the Open Orders and Fulfilled Orders later on in the process.
// In the original Order.cvs file the ShippedDate is empty (NULL) for all Orders that have not been shipped yet, 
// we chahge it to 9999-12-31 to avoid NULL values in the ShippedDate property.

// Now that we have normalized the dates, we will create the Order Node and copy the properties from the OrderTmp Node to the Order Node.
MATCH (n:OrderTmp)
CREATE (m:Order)
SET m = properties(n);

// Now that we have created the Order Node, we will delete the OrderTmp Node.
MATCH (n:OrderTmp) DETACH DELETE  n;

// We will connect the Order to the respective Customer, Shipper and Employee
MATCH (c:Customer),(o:Order)
WHERE c.CustomerID = o.CustomerID
MERGE (o)-[:HAS_ORDER_CUSTOMER]->(c);

// We will create a ShipInfo Node to hold the shipment information and connect it to the Order and Shipper
//** NOTE **:  We could have normalized the ShipName into a separate Node, but we will keep it as a property of the ShipInfo Node for simplicity.
MATCH (n:Order), (s:Shipper)
WHERE n.ShipVia = s.ShipperID 
CREATE (n)-[:HAS_SHIPMENT_INFO]->(i:ShipInfo {ShippmentID:"SH-"+randomUUID(), ShipName:n.ShipName, ShippedDate:n.ShippedDate, Freight:n.Freight })
CREATE (i)-[:HAS_SHIPPER]->(s)
WITH n, i
MATCH (a:Address) WHERE a.Address = n.ShipAddress AND a.City = n.ShipCity AND a.Region = n.ShipRegion AND a.PostalCode = n.ShipPostalCode AND a.Country = n.ShipCountry
MERGE (i)-[:HAS_SHIPMENT_ADDRESS]->(a)
WITH n, i
WHERE NOT EXISTS((i)-[:HAS_SHIPMENT_ADDRESS]->(:Address {Address:n.ShipAddress, City:n.ShipCity, Region:n.ShipRegion, PostalCode:n.ShipPostalCode, Country:n.ShipCountry}) ) 
CREATE (a:Address {Address:n.ShipAddress, City:n.ShipCity, Region:n.ShipRegion, PostalCode:n.ShipPostalCode, Country:n.ShipCountry})
CREATE (i)-[:HAS_SHIPMENT_ADDRESS]->(a);

// We will connect the Order to the respective Employee that sold the Order
MATCH (e:Employee), (o:Order)
WHERE e.EmployeeID = o.EmployeeID 
MERGE (o)-[:SOLD_BY]->(e);

// We will remove the Order properties that were normalized
MATCH (n:Order)
REMOVE n.CustomerID, n.ShipVia, n.ShipName, n.ShipAddress, n.ShipCity, n.ShipRegion, n.ShipPostalCode, n.ShipCountry, n.Freight, n.ShippedDate, n.EmployeeID;

//-- Including Order Details in the Relationship --//
// We will import the Order Details and connect them to the respective Order and Product
LOAD CSV WITH HEADERS FROM "https://raw.githubusercontent.com/Flyer-Boy/NewApproach/refs/heads/main/NorthWindPLUS/Import/order-details.csv" AS row
MATCH (p:Product), (o:Order)
WHERE p.ProductID = row.ProductID AND o.OrderID = row.OrderID 
MERGE (o)-[details:HAS_ORDER_PRODUCT]->(p)
SET details.Quantity = toInteger(row.Quantity), details.UnitPrice = toFloat(row.UnitPrice), details.Discount = toFloat(row.Discount); 

// Create the OrderS Superset Collection and the subset OrderStatus Collection Nodes
CREATE (o:OrderS {Name: "OrderS"})-[:HAS_OPEN_ORDER_STATUS]->(:OrderStatusOpeN {Status: "Open"}),
       (o)-[:HAS_FULFILLED_ORDER_STATUS]->(:OrderStatusFulfilleD {Status: "Fulfilled"}),
       (o)-[:HAS_CANCELED_ORDER_STATUS]->(:OrderStatusCanceleD {Status: "Canceled"});

// We will connect the Order to the respective OrderStatus Collection based on the ShippedDate property. If the ShippedDate is not equal to 9999-12-31, the Order is Fulfilled, otherwise it is Open.
MATCH (f:OrderStatusFulfilleD {Status: "Fulfilled"}), (n:Order)-[:HAS_SHIPMENT_INFO]->(s:ShipInfo)
WHERE s.ShippedDate <> datetime("9999-12-31T00:00:00.000")
CREATE (f)-[:IS_FULFILLED_ORDER_STATE {FulfillDate: datetime() }]->(n); 

// We will connect the Order to the respective OrderStatus Collection based on the ShippedDate property. If the ShippedDate is equal to 9999-12-31, the Order is Open.
MATCH (o:OrderStatusOpeN {Status: "Open"}), (n:Order)-[:HAS_SHIPMENT_INFO]->(s:ShipInfo)
WHERE s.ShippedDate = datetime("9999-12-31T00:00:00.000")
CREATE (o)-[:IS_OPEN_ORDER_STATE]->(n);


// Increment the stock of all products by 150 units to simulate a restock event before the simulation begins.
// This should be done after the import to avoid any issues with the initial stock levels being too low for the simulation, resulting in old (original) Order backlogs and PO generation.
MATCH (p:Product)-[:HAS_INVENTORY_LEVEL]->(i) SET i.UnitsInStock = i.UnitsInStock+150;

//-- End of NorthWind Graph Data Model Import --//

// The Database is set up and ready to go. You can now run the queries below to extract insights from the data as it is being updated in real-time.

//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// ###### **Inventory Level Report** ######  //
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//


//  -- Remember this query as we will run it several times to see how the Inventory Level changes as we run the simulation of the NorthWind PLUS Graph Data Model.

// First run of the ###### **Inventory Level Report** ######, to see the current Inventory Level of all Products in the system just after the import.

// To visualize the Product's Inventory Levels, Supply Orders (RFQ Approved) pending fulfillment, Stock Threshold, Open Customer Orders, 
// and Open PO's to resupply from Today on the Graph console, use the following query:
  // Product Supply/Demand Dashboard -- one row per Product, ordered by name
  MATCH ()-[:IS_AVAILABLE_PRODUCT]-(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel),
        (p)-[:HAS_REORDER_LEVEL]->(r:ReorderLevel),
        (p)-[:HAS_SUPPLY_ORDER]->(suo:OrderLevel)
  // Open Customer Order demand for this Product
  OPTIONAL MATCH (:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE]->(o:Order)-[details:HAS_ORDER_PRODUCT]->(p)
  WITH p, inv, r, suo,
       count(DISTINCT o) AS OpenCustomerOrders,
       coalesce(sum(details.Quantity), 0) AS QtyDemanded
  // Quantity confirmed by an approved RFQ, not yet delivered by the Warehouse
  OPTIONAL MATCH (po:PurchaseOrder)-[:HAS_APPROVED_RFQ]->(:RFQ)-[rfi:HAS_RFQ_ITEM]->(p)
  WHERE NOT (po)-[:HAS_WAREHOUSE_DELIVERY]->()
  WITH p, inv, r, suo, OpenCustomerOrders, QtyDemanded,
       coalesce(sum(rfi.RFQqt), 0) AS QtyApprovedRFQPendingDelivery
  // Quantity requested via an open PO that does NOT yet have an approved RFQ
  // (excluded here to avoid double-counting the same units already captured above)
  OPTIONAL MATCH (po2:PurchaseOrder)-[poi2:HAS_PO_ITEM]->(p)
  WHERE ((po2)<-[:IS_NEW_PO_STATE]-(:NewPoS)
      OR (po2)<-[:IS_PRIORITY_PO_STATE]-(:PriorityPoS)
      OR (po2)<-[:IS_APPROVED_PO_STATE]-(:ApprovedPoS)
      OR (po2)<-[:IS_SUBMITTED_PO_STATE]-(:SubmittedPoS))
    AND NOT (po2)-[:HAS_APPROVED_RFQ]->(:RFQ)
  WITH p, inv, r, suo, OpenCustomerOrders, QtyDemanded, QtyApprovedRFQPendingDelivery,
       coalesce(sum(poi2.POqt), 0) AS QtyOpenPOsNotYetConfirmed
  RETURN p.ProductName AS ProductName,
         inv.UnitsInStock AS UnitsInStock,
         r.StockThreshold AS StockThreshold,
         suo.UnitsOnOrder AS UnitsOnOrder_Tracked,
         QtyApprovedRFQPendingDelivery AS QtyApprovedRFQPendingDelivery,
         QtyOpenPOsNotYetConfirmed AS QtyOpenPOsNotYetConfirmed,
         (QtyApprovedRFQPendingDelivery + QtyOpenPOsNotYetConfirmed) AS TotalIncomingQty,
         OpenCustomerOrders AS OpenCustomerOrders,
         QtyDemanded AS QtyDemanded
  ORDER BY ProductName;


//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//--**--**--**---------------------------------------------------------------- PLUS ----------------------------------------------------------------**--**--**--//
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//


// The following nodes and relationships are an extension of the Model.   
// This is an ambitious project in which I am adding a full ontology to this old model and making it a 360 full-cycle process with everything I can add. 
// When the Graph model is completed, I will create the Python loop applications that will simulate each part of the model separately (Random Customer Orders, PO generation for low inventory, 
// PO vetting with 3+ vetting levels, Supplier RFQ submission for incoming PO’s, RFQ vetting, Inventory update as PO’s are fulfilled, Customer Order fulfillment, Inventory update, Customer order shipping,
// recommendation engine update, etc.. ) so you can run them in paralell and see if the Graph holds the load.

// The following Cypher commands will create the base schemas for the NorthWind PLUS Graph Data Model.

// Disclaimer: You will notice that the Graph database will call your attention for "a part of a query contains multiple disconnected patterns, this will build a cartesian product between all those parts." 
// This is because the Graph Database does not now that we are referencing Domain collections that only have one instance of each Node. 
// The Graph Database is just warning you that it will create a cartesian product, but in this case it is not a problem as we are referencing Domain collections that only have one instance of each Node.


// Disclaimer on the Employee Directory: The following Cypher commands are for demonstration purposes only. 
// They are not intended for production use and may require further customization to fit specific business needs.
// A proper employee directory system would be used in a real-world scenario (idelly on a graph), and the relationships between employees and roles would be managed through an HR system or similar.
// This would be an entire system in itself, but for the purpose of this demo, we will create a simplified version of an employee directory and role management system within the NorthWind PLUS Graph Data Model.
// They will not be properly normalized as they are not the focus of this demo, but they will serve the purpose of demonstrating the workflow and relationships between employees, roles, and the procurement process.


// Create the Employee Directory Domain Collection Node for our demo. (In real life, this would come from the company's Active Directory or other systems.)
CREATE (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"});

// Create the relationship between the EmployeeDirectorY and all the Employees. 
MATCH  (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (e:Employee) 
CREATE (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e);


// Create the Procurement Roles. 
// The RolE is one of those exceptions where we will keep the properties of the Role in the Node itself as they are somewhat part of the Role Identity and not a state or context.
// We could have them in a separate Node, but for simplicity we will keep them in the RolE Node.
MATCH (r:RoleS {Name:"RoleS"})
	CREATE (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"Procurement Assistant", Description:"Procurement Assistant / Coordinator", Rules:"Submits purchase orders based on inventory level and demand, tracks deliveries, and coordinates day-to-day tactical tasks"}),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"SupplierApprover", Description:"Supplier Approver", Rules:"Approves Suppliers in the System"}),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"Level1Approver", ApprovalBase:0.00, ApprovalLimit:5000.00, Description:"Level 1 Approver", Rules:"Approves PO with a Budget above 0.00 and up to 5000.00"}),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"Level2Approver", ApprovalBase:5000.00, ApprovalLimit:12500.00, Description:"Level 2 Approver", Rules:"Approves PO with a Budget above 5000.00 and up to 12500.00"}),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"Level3Approver", ApprovalBase:12500.00,ApprovalLimit:500000.00, Description:"Level 3 Approver", Rules:"Approves PO with a Budget above 12500.00 and up to 500000.00"}),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"Buyer" , Description:"Buyer / Purchasing Officer", Rules:"Manages specific product categories, handles routine vendor discovery, and executes purchase transactions."}),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"WarehouseClerk", Description:"Warehouse Clerk", Rules:"Receives and inspects incoming shipments, updates inventory records, and ensures proper storage of goods."} ),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"Finance", Description:"Finance Officer", Rules:"Manages financial transactions, processes payments, and maintains financial records."} ),
      (r)-[:HAS_ROLE_TITLE]->(:RolE {Title:"ProcurementPolicyAdmin", Description:"Procurement Policy Administrator", Rules:"Maintains the procurement approval policy: the only role allowed to change the Level 1/2/3 PO approval bands (ApprovalBase/ApprovalLimit). Every change is recorded as a PolicyChange."});   // v2.3.2

// Create the Supplier States.
CREATE (v:SupplierS {Name:"SupplierS"})-[:HAS_SUPPLIER_PENDING_STATE]->(:PendingSupplierS {Name:"PendingSupplierS"}),
       (v)-[:HAS_SUPPLIER_APPROVED_STATE]->(:ApprovedSupplierS {Name:"ApprovedSupplierS"}),
       (v)-[:HAS_SUPPLIER_REJECTED_STATE]->(:RejectedSupplierS {Name:"RejectedSupplierS"});
       
// Add the existing Suppliers to the ApprovedSupplierS state.
MATCH (a:ApprovedSupplierS {Name:"ApprovedSupplierS"}), (s:Supplier)
CREATE (a)-[:IS_SUPPLIER_APPROVED_STATE]->(s);


// Now create the additional employees who will be part of the Supplier, PO, and RFQ vetting workflows. 
MATCH (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (va:RolE {Title:"SupplierApprover"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e1:Employee {Email:"Adam.Smith@northwind.com", EmployeeID: "10", Extension: "1234" } )-[:HAS_PERSON]->(:Person {FirstName:"Adam", LastName:"Smith", BirthDate:"1989-07-02 00:00:00.000", PersonalPhone:"9551062551", PersonalEmail:"Adam@email.com"}), (e1)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(va),
        (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e2:Employee {Email:"Mary.Jane@northwind.com", EmployeeID: "11", Extension: "1235" } )-[:HAS_PERSON]->(:Person {FirstName:"Mary", LastName: "Jane", BirthDate:"1995-09-10 00:00:00.000",  PersonalPhone:"909870092", PersonalEmail:"Mary@email.com" }), (e2)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(va);

// Now we will create 2 employees that will be part of the PO vetting workflow with Level 1 approver authority. 
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (l1:RolE {Title:"Level1Approver"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e3:Employee {Email:"Gloria.Gaynor@northwind.com", EmployeeID: "12", Extension: "1236" })-[:HAS_PERSON]->(:Person {FirstName:"Gloria", LastName: "Gaynor", BirthDate:"1983-09-7 00:00:00.000", PersonalPhone:"559831373", PersonalEmail:"Gloria@email.com"}), (e3)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(l1);

MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (l1:RolE {Title:"Level1Approver"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e3:Employee {Email:"Gabriel.Garcia@northwind.com", EmployeeID: "21", Extension: "1246" })-[:HAS_PERSON]->(:Person {FirstName:"Gabriel", LastName: "Garcia", BirthDate:"1997-03-6 00:00:00.000", PersonalPhone:"559931373", PersonalEmail:"Gabriel@email.com"}), (e3)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(l1);

// Now we will create 2 employees that will be part of the PO vetting workflow with Level 2 approver authority.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (l2:RolE {Title:"Level2Approver"})       
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e4:Employee {Email:"Sara.Vaughan@northwind.com", EmployeeID: "13", Extension: "127" })-[:HAS_PERSON]->(:Person {FirstName:"Sara", LastName: "Vaughan", BirthDate:"1984-03-27 00:00:00.000", PersonalPhone:"4849810343", PersonalEmail:"Sara@email.com"}), (e4)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(l2);

MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (l2:RolE {Title:"Level2Approver"})       
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e4:Employee {Email:"Steve.Martin@northwind.com", EmployeeID: "22", Extension: "1247" })-[:HAS_PERSON]->(:Person {FirstName:"Steve", LastName: "Martin", BirthDate:"1984-03-27 00:00:00.000", PersonalPhone:"4849910343", PersonalEmail:"Steve.Martin@email.com"}), (e4)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(l2);


// Now we will create 2 employees that will be part of the PO vetting workflow with Level 3 approver authority.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (l3:RolE {Title:"Level3Approver"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e5:Employee {Email:"Christine.McVie@northwind.com", EmployeeID: "14", Extension: "1238" })-[:HAS_PERSON]->(:Person {FirstName:"Christine", LastName: "McVie",  BirthDate:"1973-07-12 00:00:00.000",  PersonalPhone:"9998344731", PersonalEmail:"Christine@email.com"}), (e5)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(l3);

MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (l3:RolE {Title:"Level3Approver"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e5:Employee {Email:"Carmen.Miranda@northwind.com", EmployeeID: "23", Extension: "1248" })-[:HAS_PERSON]->(:Person {FirstName:"Carmen", LastName: "Miranda",  BirthDate:"1979-02-09 00:00:00.000",  PersonalPhone:"8898344731", PersonalEmail:"Carmen.Miranda@email.com"}), (e5)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(l3);

// Now we will create 1 employees that will be part of the Procurement team with Buyer and Procurement Assistant roles.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (p:RolE {Title:"Buyer"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e6:Employee {Email:"Cloe.Bailey@northwind.com", EmployeeID: "15", Extension: "1239" })-[:HAS_PERSON]->(:Person {FirstName:"Cloe", LastName: "Bailey",  BirthDate:"1998-07-01 00:00:00.000", PersonalPhone:"998195044", PersonalEmail:"Cloe@email.com"}), (e6)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(p);

// Now we will create 3 employees that will be part of the Procurement team with Procurement Assistant roles.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (pa:RolE {Title:"Procurement Assistant"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e7:Employee {Email:"Albert.Camus@northwind.com", EmployeeID: "16", Extension: "1240" })-[:HAS_PERSON]->(:Person {FirstName:"Albert", LastName: "Camus",  BirthDate:"1993-11-07 00:00:00.000", PersonalPhone:"983435644", PersonalEmail:"Albert@email.com"}), (e7)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(pa);

MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (pa:RolE {Title:"Procurement Assistant"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e7:Employee {Email:"Bernard.Shaw@northwind.com", EmployeeID: "17", Extension: "1241" })-[:HAS_PERSON]->(:Person {FirstName:"Bernard", LastName: "Shaw",  BirthDate:"1983-07-26 00:00:00.000", PersonalPhone:"978535644", PersonalEmail:"Bernard@email.com"}), (e7)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(pa);

MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (pa:RolE {Title:"Procurement Assistant"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e7:Employee {Email:"Carlos.Santana@northwind.com", EmployeeID: "18", Extension: "1242" })-[:HAS_PERSON]->(:Person {FirstName:"Carlos", LastName: "Santana",  BirthDate:"1987-07-20 00:00:00.000", PersonalPhone:"97853474", PersonalEmail:"Carlos@email.com"}), (e7)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(pa);


//We will create 2 Employees with a Warehouse Clerk role to manage the warehouse and the inventory.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (wk:RolE {Title:"WarehouseClerk"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e8:Employee {Email:"John.Doe@northwind.com", EmployeeID: "19", Extension: "1243" })-[:HAS_PERSON]->(:Person {FirstName:"John", LastName: "Doe",  BirthDate:"1990-07-20 00:00:00.000", PersonalPhone:"95644474", PersonalEmail:"John@email.com"}), (e8)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(wk);

MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (wk:RolE {Title:"WarehouseClerk"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e8:Employee {Email:"James.Ingram@northwind.com", EmployeeID: "24", Extension: "1253" })-[:HAS_PERSON]->(:Person {FirstName:"James", LastName: "Ingram",  BirthDate:"1980-07-20 00:00:00.000", PersonalPhone:"95656774", PersonalEmail:"James.Ingram@email.com"}), (e8)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(wk);


// We will create the Finance role and one employee to manage the finance and the payments.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (f:RolE {Title:"Finance"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e9:Employee {Email:"Florence.Welch@northwind.com", EmployeeID: "20", Extension: "1244" })-[:HAS_PERSON]->(:Person {FirstName:"Florence", LastName: "Welch",  BirthDate:"1985-03-15 00:00:00.000", PersonalPhone:"96755574", PersonalEmail:"Florence.Welch@email.com"}), (e9)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(f);  

// v2.3.2: We will create 1 Employee with the Procurement Policy Administrator role. This is the only role allowed to change the L1/L2/L3 approval bands
// (see **Approval Policy Change** in the queries part of this script). The relate AI agent checks this role in the Graph before changing the bands on a user's behalf.
MATCH   (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"}), (pp:RolE {Title:"ProcurementPolicyAdmin"})
CREATE  (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(e10:Employee {Email:"Olivia.Bennett@northwind.com", EmployeeID: "25", Extension: "1254" })-[:HAS_PERSON]->(:Person {FirstName:"Olivia", LastName:"Bennett", BirthDate:"1982-04-18 00:00:00.000", PersonalPhone:"95712874", PersonalEmail:"Olivia.Bennett@email.com"}), (e10)<-[:IS_ACTIVE_ROLE {StartDate:datetime()}]-(pp);


// Lastly, let's create a SYSTEM user in case we need one in our demo. This user will not be part of the Employee Directory and will not have any roles assigned to it. It will be used for system-level operations only.
MATCH (ed:EmployeeDirectorY {Name:"EmployeeDirectorY"})        
CREATE (ed)-[:HAS_ACTIVE_EMPLOYEE {StartDate:datetime()}]->(:Employee {Email:"system@northwind.com", EmployeeID: "00", Extension: "0000" });


// Create a random Customer order with 1 to 11 products. We will execute this a few times to create some Open Orders to fulfill later.
// The bellow command will create 50 Random Customer orders.
UNWIND range(1, 50) AS i
CALL (i)  {with i
MATCH (e:Employee)-[]-(:RolE {Title: "Sales Representative"}), (op:OrderStatusOpeN {Status: "Open"})
WITH e, op
ORDER BY rand() LIMIT 1
MATCH (c:Customer) 
WITH e, c, op
ORDER BY rand() LIMIT 1
CREATE (o:Order {OrderID: "CO-"+left(randomUUID(),5)+right(randomUUID(),5) , OrderDate:datetime(), RequiredDate:datetime()+duration("P7D")})<-[:IS_OPEN_ORDER_STATE]-(op)
CREATE (o)-[:HAS_ORDER_CUSTOMER]->(c) 
CREATE (o)-[:SOLD_BY]->(e)
WITH o
MATCH (p:Product)-[]-(:ProductStatusAvailablE {Status: "Available"}) 
ORDER BY rand() LIMIT toInteger(round(rand()*10 + 1))
CREATE (o)-[:HAS_ORDER_PRODUCT {Quantity: toInteger(round(rand()*19)+1), UnitPrice:p.UnitPrice, Discount: rand()*0.07}]->(p)
};

// ###### Run the **Inventory Level Report** ######  
// You will see how the Inventory Level changes after the random Customer Orders were created.
// Feel free to run the above Cypher command multiple times to create more random Customer Orders and see how the Inventory Level changes after each run.


// You will notice that the above Cypher command creates a random Customer Order with 1 to 11 products and it only creates one new Order node per Order and the rest is managed by the relatioships.
// Unlike Relational databases, where you would likely have to create new records for each Item in the Order table, 
// in a Graph database you can create a single Order node and connect it to multiple Product nodes with the HAS_ORDER_PRODUCT relationship, 
// which can hold the Quantity, UnitPrice, and Discount properties for each product in the order.

// Let's check which Products have Stock Levels below the Restock Threshold level so we can place new POs with their respective Suppliers. 
// We will set a minimum order quantity based on the current stock level and the reorder threshold. 
MATCH (s:Supplier)-[]->(p:Product)<-[]-(a:ProductStatusAvailablE),(r:ReorderLevel)<-[]-(p)-[]->(i:InventoryLevel) WHERE i.UnitsInStock <= r.StockThreshold
 RETURN DISTINCT  s.SupplierID, s.CompanyName, p.ProductName, p.ProductID, i.UnitsInStock, r.StockThreshold, (r.StockThreshold)-i.UnitsInStock+(r.StockThreshold/2) as MinOrder
 ORDER BY s.SupplierID ;

// Let's check the open Customer Orders by Product. 
MATCH (p:Product)<-[cop:HAS_ORDER_PRODUCT]-(o:Order)-[]-(op:OrderStatusOpeN {Status: "Open"}) RETURN p.ProductID, SUM(cop.Quantity) ORDER BY p.ProductID;

// Creating PO's states schemas in preparation for the PO Vetting process.

// For PO States, I will create the respective Node Labels and property names.   
// Create the PO Domain Collection Nodes.
// The "PoS" Node/Collection is the superset of all the PO States. 
CREATE (t:PoS {Name:"PoS"})-[:HAS_NEW_PO_STATE]->(:NewPoS {Name:"NewPoS"}),
       (t)-[:HAS_APPROVED_PO_STATE]->(:ApprovedPoS {Name:"ApprovedPoS"}),
       (t)-[:HAS_REJECTED_PO_STATE]->(:RejectedPoS {Name:"RejectedPoS"}),
       (t)-[:HAS_SUBMITTED_PO_STATE]->(:SubmittedPoS {Name:"SubmittedPoS"}),
       (t)-[:HAS_CLOSED_PO_STATE]->(:ClosedPoS {Name:"ClosedPoS"}),
       (t)-[:HAS_CANCELLED_PO_STATE]->(:CancelledPoS {Name:"CancelledPoS"}),      // v2.3.3: rejected POs the Procurement Assistant decided not to resubmit
       (t)-[:HAS_PRIORITY_PO_STATE]->(:PriorityPoS {Name:"PriorityPoS"});         // v2.3.4: POs raised to free stuck Customer Orders, waiting for L3

// Procurement Perspective: As we move the POs through the Vetting process, we will connect the PO State to the POs.
// We will use the following Ontology for this:
// For Approved POs: (PO)<-[:IS_APPROVED_PO_STATE {Date:datetime()}]-(:ApprovedPoS {Name:"ApprovedPoS"}) - POs approved during the vetting workflow. 
// For Rejected POs: (PO)<-[:IS_REJECTED_PO_STATE {Date:datetime()}]-(:RejectedPoS {Name:"RejectedPoS"}) - POs rejected during the vetting workflow. 
// For Submitted POs: (PO)<-[:IS_SUBMITTED_PO_STATE {Date:datetime()}]-(:SubmittedPoS {Name:"SubmittedPoS"}) - Approved POs submitted to the Supplier so they can send an RFQ. 
// For Closed POs: (PO)<-[:IS_CLOSED_PO_STATE {Date:datetime()}]-(:ClosedPoS {Name:"ClosedPoS"}) - POs closed (RFQ approved and products delivered, all RFQs rejected, PO canceled, etc.).

// We will also create a collection of POs for the Supplier to see only the POs that matter to them. We will use them later in the PO Submission and RFQ process.
// Suppliers must have a collection to hold the New POs so they can query, "What new/open POs do I have to submit RFQs for?" You might say: "Easy, check all the Approved/Submitted POs from Procurement where I am the Supplier." 
// However, we don't want a query from the Supplier frontend to have access to all the Approved/Submitted POs from Procurement, but only to a subset controlled by Procurement containing their POs. 
// This subset that the Supplier has access to is the collection I am referring to. 
// Procurement will then "connect" the Submitted POs to this Supplier Collection, where the Supplier can see only the POs that matter to them.
// There is much more to access rights that I have not covered in these code comments or in my articles. However, access rights are considered throughout this model. 
// The original models/graph from which these concepts came used DRM down to the Node level. This was a huge overhead at the time, but it helped frame our work and models.
// I will write about this in an article at some point. For now, let's get our model working.

MATCH (s:Supplier)
CREATE (s)-[:HAS_SUPPLIER_NEW_PENDING_POS]->(:SupplierNewPoS {Name:"SupplierNewPoS"}), // Answers to supplier question: Do I have any new PO's  
       (s)-[:HAS_SUPPLIER_OPEN_POS]->(:SupplierOpenPoS {Name:"SupplierOpenPoS"}),  // Answers to supplier question: Do I have PO's in progress that require my followup 
       (s)-[:HAS_SUPPLIER_CLOSED_POS]->(:SupplierClosedPoS {Name:"SupplierClosedPoS"});

// Supplier Perspective: As the Supplier receives POs and start submitting RFQ's we will move (disconnect/connect) the 'POs from the Supplier collections as they are addressed. 
// We will use the following Ontology for this:
// For New incoming POs: (PO)<-[:IS_SUPPLIER_NEW_PO_STATE {Date:datetime()}]-(:SupplierNewPoS {Name:"SupplierNewPoS"}) - New POs submitted by Buyer. 
// For Open/Replied POs: (PO)<-[:IS_SUPPLIER_OPEN_PO_STATE {Date:datetime()}]-(:SupplierOpenPoS {Name:"SupplierOpenPoS"}) - POs that the Supplier has an RFQ, is negotiating or has still to deliver the products. 
// For Closed POs: (PO)<-[:HAS_SUPPLIER_CLOSED_PO_STATE {Date:datetime()}]-(:SupplierClosedPoS {Name:"SupplierClosedPoS"}) - POs closed (RFQ approved and products delivered, all RFQs rejected, PO canceled, etc.).


//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **PO Creation**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// The Procurement Assistant will create POs for Suppliers whose Products have low Inventory Levels (nearing restock threashold level).  
// Select a random Employee with the role "Procurement Assistant".
MATCH (pa:RolE {Title: "Procurement Assistant"})-[:IS_ACTIVE_ROLE]->(e:Employee), (n:NewPoS {Name:"NewPoS"})
WITH n, e ORDER BY rand() LIMIT 1                // Select a random Procurement Assistant to create the POs for the Suppliers whose Products have low Inventory Levels (nearing restock threashold level).
MATCH (s:Supplier)-[:SUPPLIES]->(p:Product)<-[:IS_AVAILABLE_PRODUCT]-(a:ProductStatusAvailablE),  // Make sure the Product is available for sale and is supplied by the Supplier.
  (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
OPTIONAL MATCH (p)<-[poi2:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }      // Check if there are any open POs for this Product that have not yet been fulfilled.
WITH e, n, s, p, r, i, SUM(coalesce(poi2.POqt, 0)) AS AlreadyPendingQty
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()    // Check if there are any open Customer Orders for this Product that have not yet been fulfilled.
WITH e, n, s, p, r, i, AlreadyPendingQty, SUM(coalesce(op.Quantity, 0)) AS OpenOrderQty
WHERE i.UnitsInStock + AlreadyPendingQty - OpenOrderQty - (r.StockThreshold * 0.5) <= r.StockThreshold   // Check if the Product's Inventory Level is below the Reorder Threshold level, taking into account any open POs and open Customer Orders.
WITH e, n, s, COLLECT({
    Product: p,
    qty: (r.StockThreshold) - (i.UnitsInStock + AlreadyPendingQty - OpenOrderQty) + (r.StockThreshold * 2) + 1  // Calculate the minimum order quantity based on the current stock level, the reorder threshold, and any open POs and open Customer Orders, plus 1 (minimum order quantity).
}) AS orderItems
CREATE (n)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder {            // Create a new Purchase Order for the Supplier with the Products that have low Inventory Levels (nearing restock threashold level).
    PONumber: "PO-" + left(randomUUID(), 5) + right(randomUUID(), 5),
    PODate: datetime()
})
CREATE (s)<-[:PO_FOR_SUPPLIER]-(po)    // Connect the new Purchase Order to the Supplier.
CREATE (po)-[:PO_CREATED_BY {Date:datetime(), Source:"simulation"}]->(e)      // Connect the new Purchase Order to the Procurement Assistant who created it.
WITH po, orderItems, s
UNWIND orderItems AS item
MATCH (p:Product {ProductID: item.Product.ProductID})
MERGE (po)-[:HAS_PO_ITEM {POqt: item.qty, POPriceDiscount: 0.7}]->(p)   // Connect the new Purchase Order to the Products that have low Inventory Levels (nearing restock threashold level) with a 30% discount applied to the UnitPrice.
RETURN DISTINCT po.PONumber AS PONumber, s.SupplierID AS SupplierID, size(orderItems) AS ItemCount;


// ###### Run the **Inventory Level Report** ######  
// You will see how the Inventory Level changes after the POs were created. 
// You will notice that the Inventory Level has not changed yet, as the POs have not been fulfilled yet, 
// but you will see the OpePO quantys in the report, which are the quantities of products that are on open POs that have not yet been fulfilled.

// Check the POs that were created: 
MATCH n=(p:PurchaseOrder)-[]->() RETURN n ;

//Let's get the PO costs per product and the total cost per PO.
MATCH (p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product), 
      (p)-[:PO_FOR_SUPPLIER]-(s:Supplier)
WITH p, s, id, i, (id.POqt * i.UnitPrice) AS EstimatedCost
// Find the total cost for each specific purchase order.
MATCH (p)-[r:HAS_PO_ITEM]->(otherItem:Product)
WITH p, s, id, i, EstimatedCost, sum(r.POqt * otherItem.UnitPrice) AS TotalPurchaseOrderCost
RETURN p.PONumber, 
       p.PODate, 
       s.SupplierID, 
       s.CompanyName, 
       i.ProductName, 
       id.POqt, 
       i.UnitPrice, 
       EstimatedCost, 
       TotalPurchaseOrderCost
ORDER BY s.SupplierID, p.PONumber;



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **PO Vetting**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// We will do a 3+1 Level Vetting process folowing the PO Budget approval level of each Procurement Approver as defined by their Role.

//Summary of New (pending approval) POs by Total Cost (we will apply a ~30% standard discount by Suppliers as product cost).
MATCH (:NewPoS {Name:"NewPoS"})-[r]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier) 
RETURN p.PONumber, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS EstimatedCost ORDER BY EstimatedCost;

// **Level 1 vetting**

// Level 1 is now ready to vet the New (pending approval) POs.
// For our Demo, we will Reject two POs at Level 1 so we have one instance (we will resubmit one of them later)
MATCH (l1:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level1Approver"}), (a:RejectedPoS {Name:"RejectedPoS"})
WITH a, ro, l1 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier) 
WITH a, ro, l1, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost ORDER BY p LIMIT 2
WHERE POCost > ro.ApprovalBase  
CREATE (p)-[:HAS_L1_PO_REJECTION {Date:datetime(), Source:"simulation", Comment:"This PO is rejected by L1 due to..< Rejection justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l1),
      (a)-[:IS_REJECTED_PO_STATE {Date:datetime()}]->(p)
DELETE np;


// Let's have the L1 approver approve all the remaining applicable POs.
// We select the POs that are below the L1 Approval Limit and move them to the Approved State. For Demo purposes we will only approve 20 PO's here
MATCH (l1:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level1Approver"}), (a:ApprovedPoS {Name:"ApprovedPoS"})
WITH a, ro, l1 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier) 
WITH a, ro, l1, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost ORDER BY p LIMIT 20
WHERE POCost > ro.ApprovalBase AND POCost <= ro.ApprovalLimit
CREATE (p)-[:HAS_L1_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by L1 due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l1),
      (a)-[:IS_APPROVED_PO_STATE {Date:datetime()}]->(p)
DELETE np;

// Level 1 is now ready to vet the New (pending approval) POs whose cost exceeds the Level 1 approval limit, so they cannot fully approve them, 
// however, they will still vet them so the next Approval level can continue the approval process. 
MATCH (l1:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level1Approver"}) 
WITH  ro, l1 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier) 
WITH  ro, l1, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost 
WHERE POCost > ro.ApprovalBase AND POCost > ro.ApprovalLimit
CREATE (p)-[:HAS_L1_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by L1 due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l1);


// The following command is not supported by Cypher/GQL, but it would be very helpful if it were, as one Cypher command would suffice for both CASES. 
// I am commenting it out and leaving it here as an enhancement request for the Graph Database provider. 

// MATCH (l1:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level1Approver"}), (a:ApprovedPoS {Name:"ApprovedPoS"})
// WITH a, ro, l1 ORDER BY rand() LIMIT 1
// MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier) 
// WITH a, ro, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS EstimatedCost ORDER BY EstimatedCost
// CREATE (p)-[:HAS_L1_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by L1 due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l1)
//   CASE EstimatedCost > ro.ApprovalBase AND EstimatedCost < ro.ApprovalLimit
//       CREATE (a)-[:IS_APPROVED_PO_STATE {Date:datetime()}]->(p),
//       DELETE np
//   ELSE END;

// **Level 2 vetting**

// Now we move to Level 2 vetting - similar to Level 1, but we will check whether L1 has already approved the PO.
MATCH (l2:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level2Approver"}), (a:ApprovedPoS {Name:"ApprovedPoS"})
WITH a, ro, l2 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier), (p)-[:HAS_L1_PO_APPROVAL]-()
WITH a, ro, l2, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost
WHERE POCost > ro.ApprovalBase AND POCost <= ro.ApprovalLimit
CREATE (p)-[:HAS_L2_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by L2 due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l2),
      (a)-[:IS_APPROVED_PO_STATE {Date:datetime()}]->(p)
DELETE np;

// Level 2 is now ready to vet the New (pending approval) POs whose cost exceeds the Level 2 approval limit, so they cannot fully approve them, 
// however, they will still vet them so the next Approval level can continue the approval process.

// For our Demo, we will Reject one PO at level 2 so we have one instance s these PO will not be approved by L3 as it will be rejected at L2 despite the fact that they were approved at L1 and beyond the L2 approval limit.
MATCH (l2:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level2Approver"}), (a:RejectedPoS {Name:"RejectedPoS"})
WITH a, ro, l2 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier), (p)-[:HAS_L1_PO_APPROVAL]-()
WITH a, ro, l2, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost ORDER BY p LIMIT 1
WHERE POCost > ro.ApprovalBase AND POCost > ro.ApprovalLimit
CREATE (p)-[:HAS_L2_PO_REJECTION {Date:datetime(), Source:"simulation", Comment:"This PO is rejected by L2 due to..< Rejection justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l2),
      (a)-[:IS_REJECTED_PO_STATE {Date:datetime()}]->(p)
DELETE np;


MATCH (l2:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level2Approver"}) 
WITH  ro, l2 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier), (p)-[:HAS_L1_PO_APPROVAL]-()
WITH  ro, l2, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost
WHERE POCost > ro.ApprovalBase AND POCost > ro.ApprovalLimit
CREATE (p)-[:HAS_L2_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by L2 due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l2);


// **Level 3 vetting**

//Finally, Level 3 vetting  
// For our Demo, we will Reject one PO at level 3 so we have one instance  
MATCH (l3:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level3Approver"}), (a:RejectedPoS {Name:"RejectedPoS"})
WITH a, ro, l3 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier), (p)-[:HAS_L2_PO_APPROVAL]-()
WITH a, ro, l3, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost ORDER BY p LIMIT 1
WHERE POCost > ro.ApprovalBase AND POCost <= ro.ApprovalLimit 
CREATE (p)-[:HAS_L3_PO_REJECTION {Date:datetime(), Source:"simulation", Comment:"This PO is rejected by L3 due to..< Rejection justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l3),
      (a)-[:IS_REJECTED_PO_STATE {Date:datetime()}]->(p)
DELETE np;


// Level 3 will approve the two remaining PO's , so we leave some PO's pending approval. 
MATCH (l3:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Level3Approver"}), (a:ApprovedPoS {Name:"ApprovedPoS"})
WITH a, ro, l3 ORDER BY rand() LIMIT 1
MATCH (:NewPoS {Name:"NewPoS"})-[np]->(p:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier), (p)-[:HAS_L2_PO_APPROVAL]-()
WITH a, ro, l3, np, p, SUM((id.POqt * (i.UnitPrice*id.POPriceDiscount))) AS POCost ORDER BY p LIMIT 2
WHERE POCost > ro.ApprovalBase AND POCost <= ro.ApprovalLimit
CREATE (p)-[:HAS_L3_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by L3 due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(l3),
      (a)-[:IS_APPROVED_PO_STATE {Date:datetime()}]->(p)
DELETE np;



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **PO Resubmission**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Remember those PO's that were rejected, well, we will now act as one of the Procurement Assistants that had one PO rejected and have him/her resubmit the PO
// Notice that the New PO will point back to the Rejected one for auditing and added context 
MATCH (re:RejectedPoS)-[:IS_REJECTED_PO_STATE]->(rpo:PurchaseOrder)-[:PO_CREATED_BY]->(e:Employee),
      (rpo)-[:PO_FOR_SUPPLIER]->(s:Supplier),
      (n:NewPoS {Name:"NewPoS"})
WHERE NOT ()-[:HAS_PREVIOUS_PO]->(rpo)
WITH n, rpo, e, s ORDER BY rand() LIMIT 1
MATCH (rpo)-[:HAS_PO_ITEM]->(p)<-[:SUPPLIES]-(s),
      (p)<-[:IS_AVAILABLE_PRODUCT]-(:ProductStatusAvailablE),
      (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
OPTIONAL MATCH (p)<-[poi2:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH rpo, e, n, s, p, r, i, SUM(coalesce(poi2.POqt, 0)) AS AlreadyPendingQty
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH rpo, e, n, s, p, r, i, AlreadyPendingQty, SUM(coalesce(op.Quantity, 0)) AS OpenOrderQty
WHERE i.UnitsInStock + AlreadyPendingQty - OpenOrderQty - (r.StockThreshold * 0.5) <= r.StockThreshold
WITH rpo, e, n, s, COLLECT({
     Product: p,
     qty: (r.StockThreshold) - (i.UnitsInStock + AlreadyPendingQty - OpenOrderQty) + (r.StockThreshold / 2)
}) AS orderItems
WHERE size(orderItems) > 0
CREATE (n)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder {
       PONumber: "PO-" + left(randomUUID(), 5) + right(randomUUID(), 5),
       PODate: datetime()
})
CREATE (s)<-[:PO_FOR_SUPPLIER]-(po)
CREATE (po)-[:PO_CREATED_BY {Date:datetime(), Source:"simulation"}]->(e)
CREATE (po)-[:HAS_PREVIOUS_PO {Resubmission_Justification: "Reason for resubmission. What changed. What was missing or not accurate in the previous one. Comments, etc. ", Date: datetime(), Source: "simulation"}]->(rpo)
WITH po, orderItems, rpo
UNWIND orderItems AS item
MATCH (p:Product {ProductID: item.Product.ProductID})
MERGE (po)-[:HAS_PO_ITEM {POqt: item.qty, POPriceDiscount: 0.7}]->(p)
RETURN DISTINCT po.PONumber AS PONumber, rpo.PONumber AS ResubmittedFrom;
 

// You can add as many vetting levels as you want, following the same pattern. Simple, isn't it? 
// v2.3.2: To change the L1/L2/L3 approval bands while the Python loops run, see **Approval Policy Change** in the queries part of this script.

// Next up in the workflow is the "Buyer", who will review the Approved POs (and vet them if needed) and submit them to the respective Suppliers so they can send their RFQs for each PO. 
// Before we start submitting POs to the Suppliers, we must create the appropriate Graph schemas for Suppliers to receive and submit RFQs, and for POs to accept or reject RFQs. 

// We will also have to Create a schemas for the PO's that have made it through the entire vetting process and are submitted to the Supplier. 
// We will do this as part of the PO submission process.

// **PO Submisson** to Suppliers (last phase of the vetting)

// Let's now put on the "Buyer" hat and do the last phase of the PO vetting.
// The Buyer will Approve and Submit the PO's to the respective Supplier. For Demo purpouse, we will limit to 10 submission and we will leave a few PO's on the Approved collection (state) pending submission 
// When the Buyer submits the PO to the Supplier 

MATCH (bu:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Buyer"}), (su:SubmittedPoS {Name:"SubmittedPoS"})
WITH su, bu ORDER BY rand() LIMIT 1
MATCH (a:ApprovedPoS {Name:"ApprovedPoS"})-[ap]->(po:PurchaseOrder)-[:PO_FOR_SUPPLIER]->(s:Supplier)-[:HAS_SUPPLIER_NEW_PENDING_POS]->(snp) 
WITH ap, s, bu, su, po, snp ORDER BY po LIMIT 10             
CREATE (po)-[:HAS_BUYER_PO_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This PO is approved by Buyer due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(bu),  // We connect the PO to the Buyer that Submitted it. 
       (su)-[:IS_SUBMITTED_PO_STATE {Date:datetime()}]->(po), // We connect the PO to the Submitted state Collection 
       (snp)-[:IS_SUPPLIER_NEW_PO_STATE {Date:datetime()}]->(po),                     // The Buyer places the PO in the Supplier's NewPoS collection 
       (po)-[:HAS_SUPPLIER_NEW_RFQ]->(:PoNewRFQ {Name:"PoNewRFQ"}),             // The Buyer creats the PO's state collections for upcoming RFQ's vetting process - The firts one is PoNewFRQ - to hold the new RFQ's submitted by the Supplier
       (po)-[:HAS_SUPPLIER_REJECTED_RFQ]->(:PoRejectedRFQ {Name:"PoRejectedRFQ"})    // The second one is the PoRejectedRFQ - to hold the Rejected RFQ's as there could be more than one rejection in the vetting
                                                              // we don'tt need a collection to hold the Approved RFQ as there will only be one and we can connect it directly to the PO
DELETE ap;                                                    // We remove the PO from the Approved state as we have connected it to Submitted earlier. 

// As we move the 'RFQs through the Vetting process, we will connect the respective RFQ State to the RFQs.
// We will use the following Ontology for this:
// For Approved RFQs: We connect the PO to the RFQ as: (PO)-[:HAS_APPROVED_RFQ]->(RFQ)   
// For Rejected RFQs: (PO)-[:HAS_SUPPLIER_REJECTED_RFQ]->(:PoRejectedRFQ {Name:"PoRejectedRFQ)"})-[:IS_SUPPLIER_REJECTED_RFQ_STATE {Date:datetime()}]->(RFQ) - hold the RFQ's that were rejected during the vetting workflow. 
// And, just as we did in the PO vetting, each employee that participated in the vetting process will be connected to the RFQ with the timedate and justification for the vetting  



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// ** Supplier RFQ**  
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Next step, Suppliers will check what are the Open PO's and submit the respective RFQ's (they will apply the 30% discount on the products) 

MATCH (su:Supplier)-[np:HAS_SUPPLIER_NEW_PENDING_POS]->()-[r]->(po)-[pq:HAS_PO_ITEM]-(p), (po)-[:HAS_SUPPLIER_NEW_RFQ]->(snr), (su)-[:HAS_SUPPLIER_OPEN_POS]->(sop) 
WITH su, r, po, snr, sop, COLLECT({
    Product: p, 
    qty: pq.POqt,              // The Supplier will enter the Quantity of products they will supply in the RFQ
    cost: p.UnitPrice * 0.7    // The Supplier will enter the discount they will provide in their RFQ
}) AS rfqItems
CREATE (rfq:RFQ {
    RFQNumber: "RFQ-" + left(randomUUID(), 5) + right(randomUUID(), 5), 
    RFQDate: datetime(), 
    RFQComments: "Thanks for your order, we are able to supply the full PO product request at the discounted price negotiated on our master agreement"})-[:IS_RFQ_FOR_PO]->(po), // We create the RFQ
(rfq)-[:RFQ_FROM_SUPPLIER]->(su),    // We connect the RFQ to the Suppier 
(snr)-[:IS_SUPPLIER_NEW_RFQ]->(rfq),  // We place the RFQ in the PO's new RFQ state collection 
(sop)-[:IS_SUPPLIER_OPEN_PO_STATE {Date:datetime()}]->(po)    // We move the PO to the Supplier Open PO's (with RFQ submitted)
DELETE r                              // We remove the PO from the Supplier New PO's
WITH rfq, rfqItems
UNWIND rfqItems AS item
MATCH (p:Product {ProductID: item.Product.ProductID})
MERGE (rfq)-[:HAS_RFQ_ITEM {RFQqt: item.qty, RFQcost: item.cost}]->(p);  // We add the RFQ data (product quantity and unit cost) in the Relationship of the RFQ



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **RFQ Vetting**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Lets Compare the PO Budget to the RFQ Costs and check our Inventory Levels prior to approving the RFQ.
MATCH (su:SubmittedPoS)-[]->(po)-[:HAS_SUPPLIER_NEW_RFQ]->(pnr)-[r:IS_SUPPLIER_NEW_RFQ]->(rfq:RFQ)-[rfi:HAS_RFQ_ITEM]-(p)<-[poi:HAS_PO_ITEM]-(po), (inv)<-[:HAS_INVENTORY_LEVEL]-(p)-[:HAS_SUPPLY_ORDER]-(suo)
WHERE poi.POqt * (p.UnitPrice * poi.POPriceDiscount) >= rfi.RFQqt * rfi.RFQcost
RETURN po.PONumber, rfq.RFQNumber ,p.ProductID, poi.POqt, poi.POqt * (p.UnitPrice * poi.POPriceDiscount) as POBudget,  rfi.RFQqt, rfi.RFQqt * rfi.RFQcost AS RFQcost, inv.UnitsInStock, suo.UnitsOnOrder;


// To keep things simple we will have only the Buyer, who was the last level of the PO Approval and the one who submitted the PO, to vet the RFQ. 
// Alternatively, we could have a 3+1 Level RFQ approval just as we did with the PO 

// We will reject one RFQs just to have an instance and be able to query it later 
MATCH (bu:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Buyer"}) 
WITH bu ORDER BY rand() LIMIT 1
MATCH (su:SubmittedPoS)-[]->(po)-[:HAS_SUPPLIER_NEW_RFQ]->(pnr)-[r:IS_SUPPLIER_NEW_RFQ]->(rfq)-[rfi:HAS_RFQ_ITEM]->(p)<-[poi:HAS_PO_ITEM]-(po), (po)-[:HAS_SUPPLIER_REJECTED_RFQ]->(prr)
WHERE poi.POqt * (p.UnitPrice * poi.POPriceDiscount) >= rfi.RFQqt * rfi.RFQcost
WITH bu, pnr, prr, po, p, r, poi, rfq, rfi 
ORDER BY po.PONumber DESC LIMIT 1
CREATE (rfq)-[:HAS_BUYER_RFQ_REJECTION {Date:datetime(), Source:"simulation", Comment:"This RFQ is rejected by Buyer due to..< Rejection justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(bu),      // We conect the rfq to the Buyer with the datetime of the Approval and the Buyer justification 
        (prr)-[:IS_SUPPLIER_REJECTED_RFQ_STATE {Date:datetime()}]->(rfq)   // We connect the rfq to the PO's PoRejectedRFQ state collection
DELETE r;   

// The Supplier can then submit another FRQ and just as we did with the PO, the new RFQ will point back to the rejected one for tracking.
// For this demo we will have one radom suppier resubmit one RFQ and we will leave the other in the Rejected state pending resubmisson (so we caq query and find it)
MATCH (su:Supplier)-[np:HAS_SUPPLIER_NEW_PENDING_POS]->()-[r]->(po)-[pq:HAS_PO_ITEM]-(p), (po)-[:HAS_SUPPLIER_NEW_RFQ]->(snr), (su)-[:HAS_SUPPLIER_OPEN_POS]->(sop) 
WITH su, r, po, snr, sop, COLLECT({
    Product: p, 
    qty: pq.POqt,              // The Supplier will enter the Quantity of products they will supply in the RFQ
    cost: p.UnitPrice * 0.7    // The Supplier will enter the discount they will provide in their RFQ
}) AS rfqItems
CREATE (rfq:RFQ {
    RFQNumber: "RFQ-" + left(randomUUID(), 5) + right(randomUUID(), 5), 
    RFQDate: datetime(), 
    RFQComments: "Thanks for your order, we are able to supply the full PO product request at the discounted price negotiated on our master agreement"})-[:IS_RFQ_FOR_PO]->(po), // We create the RFQ
(rfq)-[:RFQ_FROM_SUPPLIER]->(su),    // We connect the RFQ to the Suppier 
(snr)-[:IS_SUPPLIER_NEW_RFQ]->(rfq),  // We place the RFQ in the PO's new RFQ state collection 
(sop)-[:IS_SUPPLIER_OPEN_PO_STATE {Date:datetime()}]->(po)    // We move the PO to the Supplier Open PO's (with RFQ submitted)
DELETE r                              // We remove the PO from the Supplier New PO's
WITH rfq, rfqItems
UNWIND rfqItems AS item
MATCH (p:Product {ProductID: item.Product.ProductID})
MERGE (rfq)-[:HAS_RFQ_ITEM {RFQqt: item.qty, RFQcost: item.cost}]->(p);  // We add the RFQ data (product quantity and unit cost) in the Relationship of the RFQ


// *** ISOTOPE NODES: a deliberate, isolated exception to Read-Only Nodes. ***
//
// InventoryLevel, OrderLevel, and ReorderLevel are the three places in this model where a property is genuinely mutated rather than superseded by a new relationship. Like isotopes 
// of a stable element -- same identity, different neutron count -- these are variants of the same principle, not violations of it: the volatility is isolated to small, dedicated nodes 
// rather than leaking into Product itself, so Product stays a true Proper Noun Node no matter how often its stock and order levels change underneath it.
//
// The split isn't only about isolating *that* something mutates -- it's about isolating mutation *by frequency*, and these three don't all mutate at the same rate:
//
//   - InventoryLevel.UnitsInStock and OrderLevel.UnitsOnOrder are both high-frequency, high-contention. UnitsInStock changes on every order fulfillment; UnitsOnOrder changes 
//     on every RFQ approval (incoming supply) and again on every Warehouse delivery (outgoing from "on order," incoming to stock) -- two separate write paths into the same 
//     property.
//   - ReorderLevel.StockThreshold is low-frequency by comparison, changing only via periodic recalculation (see "Update the Stock Threshold" below).
//
// Keeping all three on separate, dedicated nodes means a hot property never drags a cold one into its contention footprint, and a write to one can never block a read of another.
//
// If Graph Databases evolve into hybrid engines with native stream support, InventoryLevel and OrderLevel are the stronger candidates to become actual streams -- high write rate, real value 
// in a point-in-time history ("what was stock/on-order at 2pm Tuesday"). ReorderLevel behaves more like a periodically-recomputed business parameter than a stream -- there's less inherent 
// value in a full time-series of past thresholds versus simply knowing the current one -- so it would likely remain a conventional mutable node even in that future. 
// However, it would be ideal to keep a temporar record of its changes. 


// For our Demo we will select 8 RFQ's that are within the PO Budget (PO Budget >= RFQ Cost) and have the Buyer Approve them  
MATCH (bu:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Buyer"}) 
WITH bu ORDER BY rand() LIMIT 1
MATCH (su:SubmittedPoS)-[]->(po)-[:HAS_SUPPLIER_NEW_RFQ]->(pnr)-[r:IS_SUPPLIER_NEW_RFQ]->(rfq:RFQ)-[rfi:HAS_RFQ_ITEM]-(p)<-[poi:HAS_PO_ITEM]-(po)
WHERE poi.POqt * (p.UnitPrice * poi.POPriceDiscount) >= rfi.RFQqt * rfi.RFQcost
WITH bu, po, rfq, r, collect({poi: poi, rfi: rfi, p: p}) AS items
ORDER BY po.PONumber
LIMIT 8
UNWIND items AS item
WITH bu, po, rfq, r, item.poi AS poi, item.rfi AS rfi, item.p AS p
MATCH (inv)<-[:HAS_INVENTORY_LEVEL]-(p)-[:HAS_SUPPLY_ORDER]-(suo)
MERGE (rfq)-[:HAS_BUYER_RFQ_APPROVAL {Date:datetime(), Source:"simulation", Comment:"This RFQ is approved by Buyer due to..< Approval justification for Decision Traces - for Context Graph > - alternatively this could be placed on a separate Node  >..."}]->(bu)   // We conect the rfq to the Buyer with the datetime of the Approval and the Buyer justification 
MERGE  (po)-[:HAS_APPROVED_RFQ {Date:datetime()}]->(rfq)         // We connect the PO to the Approved RFQ   
SET    suo.UnitsOnOrder = suo.UnitsOnOrder + rfi.RFQqt           // We update the Supply Order status to reflect the Approved RFQ     
DELETE r;                                                        // We delete the connection between the PO's PoNewRFQ state collection

// Check the RFQ's that were approved and the updated Supply Order status for the products.
MATCH (su:SubmittedPoS)-[]->(po)-[:HAS_APPROVED_RFQ]->(rfq:RFQ)-[rfi:HAS_RFQ_ITEM]-(p)<-[poi:HAS_PO_ITEM]-(po), (inv)<-[:HAS_INVENTORY_LEVEL]-(p)-[:HAS_SUPPLY_ORDER]-(suo)
WHERE poi.POqt * (p.UnitPrice * poi.POPriceDiscount) >= rfi.RFQqt * rfi.RFQcost
RETURN po.PONumber, rfq.RFQNumber ,p.ProductID, poi.POqt, poi.POqt * (p.UnitPrice * poi.POPriceDiscount) as POBudget,  rfi.RFQqt, rfi.RFQqt * rfi.RFQcost AS RFQcost, inv.UnitsInStock, suo.UnitsOnOrder;

// Unlike the PO, we will not create state collections on the RFQ's as we only have one Supplier per product in this model. 
// The RFQ has been Approved but the PO remains Open for the Procurement (SubmittedPoS state) and Supplier (SupplierOpenPoS state) until it is fulfilled (products deleivered, suppliere payment made, etc.).
// We could craete other states (state collections) in both the Procurement perspective and Supplier perspective to reflect the   



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **RFQ Resubmission**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// For our Demo we will have one Supplier resubmit one RFQ that was rejected by the Buyer.
        MATCH (su:Supplier)<-[:RFQ_FROM_SUPPLIER]-(rrfq:RFQ)<-[:IS_SUPPLIER_REJECTED_RFQ_STATE]-(), (rrfq)-[:IS_RFQ_FOR_PO]-(po:PurchaseOrder)
        WHERE NOT ()-[:HAS_PREVIOUS_RFQ]->(rrfq)
        WITH su, rrfq, po ORDER BY rand() LIMIT 1
        CALL apoc.lock.nodes([rrfq])
        WITH su, rrfq, po
        WHERE NOT ()-[:HAS_PREVIOUS_RFQ]->(rrfq)
        MATCH (p)<-[pq:HAS_PO_ITEM]-(po)-[:HAS_SUPPLIER_NEW_RFQ]->(snr)
        WITH rrfq, su, po, snr, COLLECT({
            Product: p,
            qty: pq.POqt,             // The Supplier will enter the Quantity of products they will supply in the RFQ
            cost: p.UnitPrice * 0.65  // The Supplier will enter the discount they will provide in their RFQ. As this is a resubmission, the Supplier will provide a better discount than the previous RFQ
        }) AS rfqItems
        CREATE (rfq:RFQ {
            RFQNumber: "RFQ-" + left(randomUUID(), 5) + right(randomUUID(), 5),
            RFQDate: datetime(),
            RFQComments: "Thanks for your order, we resubmitting our RFQ and hope weare able to supply the full PO product request at the discounted price negotiated on our master agreement"
        })-[:IS_RFQ_FOR_PO]->(po),
        (rfq)-[:RFQ_FROM_SUPPLIER]->(su),         // We connect the RFQ to the Suppier 
        (snr)-[:IS_SUPPLIER_NEW_RFQ]->(rfq),      // We place the RFQ in the PO's new RFQ state collection 
        (rfq)-[:HAS_PREVIOUS_RFQ {Justification: "This RFQ is a resubmission of the previous rejected RFQ. The Supplier has provided additional justification and/or updated pricing and/or updated product availability."}]->(rrfq)
        WITH rfq, rfqItems, po
        UNWIND rfqItems AS item
        MATCH (p:Product {ProductID: item.Product.ProductID})
        MERGE (rfq)-[:HAS_RFQ_ITEM {RFQqt: item.qty, RFQcost: item.cost}]->(p)  // We add the RFQ data (product quantity and unit cost) in the Relationship of the RFQ
        RETURN DISTINCT rfq.RFQNumber AS RFQNumber, po.PONumber AS PONumber;

// We will not vet it yet so we can query it later and see that it is pending vetting. We can vet it in a later step.

// ###### Run the **Inventory Level Report** ######  
// You will see how the Inventory Level changes after the RFQ approval and the updated Supply Order status for the products.
// You will now see that the Supply Order status has been updated to reflect the approved RFQ quantities for each product. 
 

//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **Update the Stock Threshold**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Check the updated Stock Threshold for each Product before the update of Stock Threshold.
MATCH ()-[:IS_AVAILABLE_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]-(in), (p)-[:HAS_SUPPLY_ORDER]->(so), (p)-[:HAS_REORDER_LEVEL]->(re), (p)<-[oi:HAS_ORDER_PRODUCT]-(or)
RETURN p.ProductName, in.UnitsInStock, so.UnitsOnOrder, re.StockThreshold, toInteger((avg(oi.Quantity))) AS AverageQuantityPerOrder, min(oi.Quantity), max(oi.Quantity),count(DISTINCT (toString(or.OrderDate.year) + "-" + toString(or.OrderDate.month))) AS OrdersPerMonth ORDER BY  p.ProductName;

// ** IMPORTANT NOTE **: The Stock Threshold is a critical parameter in inventory management that determines when to reorder products.
//    It is essential to keep it updated based on the latest order data to ensure that it reflects current demand patterns and helps in maintaining optimal inventory levels.
//    The Python Simulation does not update this value, so you will have to update it from time to time depending on the Order volume you define.

// The following query will update the Stock Threshold to 150% of the average monthly order volume for each Product, based on the average quantity ordered per month for each product.
// This will help in maintaining optimal inventory levels and ensuring that products are reordered in a timely manner to meet customer demand.
// From time to time, the Stock Threshold can be recalculated based on the latest order data to ensure that it reflects current demand patterns and helps in maintaining optimal inventory levels.

MATCH ()-[:IS_AVAILABLE_PRODUCT]->(p:Product)-[:HAS_REORDER_LEVEL]->(re)
MATCH (p)<-[oi:HAS_ORDER_PRODUCT]-(o:Order)
WITH p, re,
     sum(oi.Quantity) AS TotalQuantityOrdered,
     count(DISTINCT (toString(o.OrderDate.year) + "-" + toString(o.OrderDate.month))) AS MonthsWithOrders
SET re.StockThreshold = toInteger(round((toFloat(TotalQuantityOrdered) / MonthsWithOrders) * 1.5));


// Check the Stock Threshold for each Product after the update of Stock Threshold.
MATCH ()-[:IS_AVAILABLE_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]-(in), (p)-[:HAS_SUPPLY_ORDER]->(so), (p)-[:HAS_REORDER_LEVEL]->(re), (p)<-[oi:HAS_ORDER_PRODUCT]-(or)
RETURN p.ProductName, in.UnitsInStock, so.UnitsOnOrder, re.StockThreshold, toInteger((avg(oi.Quantity))) AS AverageQuantityPerOrder, min(oi.Quantity), max(oi.Quantity),count(DISTINCT (toString(or.OrderDate.year) + "-" + toString(or.OrderDate.month))) AS OrdersPerMonth ORDER BY  p.ProductName;

// ###### Run the **Inventory Level Report** ######  
// You will see how the updated Stock Threshold affects the creation of new Purchase Orders for products that are below their Stock Threshold.

//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// GOTO **PO Creation**   ;-)
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// If you wish, after running the above command, run the entire script from **PO Creation** onward. You will see how the updated Stock Threshold affects the creation of new Purchase Orders for products that are below their Stock Threshold.
// New PO's, new PO vetting, new RFQ's, new RFQ vetting, and new product deliveries will be created based on the updated Stock Thresholds.

// I will run the PO Creation command once here so that we can have some new PO's created based on the updated Stock Thresholds.  
// This will be usefull once you run the Python code to simulate the creation of new Orders, PO and RFQ Vetting, Supplier restock, Order Fulfillment, and Inventory Updates.


// The Procurement Assistant will create POs for Suppliers whose Products have low Inventory Levels (nearing restock threashold level).  

// Select a random Employee with the role "Procurement Assistant".
MATCH (pa:RolE {Title: "Procurement Assistant"})-[:IS_ACTIVE_ROLE]->(e:Employee), (n:NewPoS {Name:"NewPoS"})
WITH n, e ORDER BY rand() LIMIT 1
MATCH (s:Supplier)-[:SUPPLIES]->(p:Product)
  <-[:IS_AVAILABLE_PRODUCT]-(a:ProductStatusAvailablE),
  (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)     // Find Products with low inventory (Inventory Level <= Restock Threshold). 
// Check if there are any active POs for this product that are either New or Approved (not yet submitted to Supplier)
OPTIONAL MATCH (p)<-[poi2:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH e, n, s, p, r, i, SUM(coalesce(poi2.POqt, 0)) AS AlreadyPendingQty
WHERE i.UnitsInStock + AlreadyPendingQty - (r.StockThreshold * 0.5) <= r.StockThreshold
WITH e, n, s, COLLECT({
    Product: p,
    qty: (r.StockThreshold) - (i.UnitsInStock + AlreadyPendingQty) + (r.StockThreshold * 2)
}) AS orderItems
CREATE (n)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder {
    PONumber: "PO-" + left(randomUUID(), 5) + right(randomUUID(), 5),
    PODate: datetime()
})
CREATE (s)<-[:PO_FOR_SUPPLIER]-(po)     // Connect the PO to the respective Supplier
CREATE (po)-[:PO_CREATED_BY {Date:datetime(), Source:"simulation"}]->(e)       // Connect the PO to the employee that created it
WITH po, orderItems, s                  // Unwind the collected products to create the items for this specific PO
UNWIND orderItems AS item
MATCH (p:Product {ProductID: item.Product.ProductID})
MERGE (po)-[:HAS_PO_ITEM {POqt: item.qty, POPriceDiscount: 0.7}]->(p)   // We add the PO items and their order quantity, in this demo we will get the unit cost as a % of the Product price 
RETURN DISTINCT po.PONumber AS PONumber, s.SupplierID AS SupplierID, size(orderItems) AS ItemCount;


// ###### Run the **Inventory Level Report** ######  
// You will see how the updated Stock Threshold affects the creation of new Purchase Orders for products that are below their Stock Threshold. 
// You will now see that new PO's have been created for Suppliers whose Products have low Inventory Levels (nearing restock threashold level).

//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **Product Delivery at Warhouse and Inventory Update**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Now that we have some RFQ's approved the respective Suppliers will ship the products. 
// This happens on the Supplier system, hopefully also running on a Graph ;-) - We could potentialy have a Graph-to-Graph (federation) integration between the Supplier and the Procurement system to automate this process.
// On our side, we will have the Warehouse Clerk receive the products and update the Inventory Levels accordingly by updating the Product's UnitsOnOrder and UnitsInStock,
// Once the Warehouse Clerk receives the products, Finance will Pay and close the PO and move it to the Closed state.

// First, we will have the Warehouse Clerk (Employee) receive the products and update the Inventory Levels accordingly.
// We will recive 5 PO's and update the Inventory Levels for the products in those PO's. We will leave a few PO's pending delivery so we can query them later and see that they are pending delivery.
MATCH (wc:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"WarehouseClerk"})
WITH wc ORDER BY rand() LIMIT 1                     // v2.3.1: pick ONE Warehouse Clerk first, so each PO line is received exactly once
MATCH (po:PurchaseOrder)-[:HAS_APPROVED_RFQ]->(rfq:RFQ)
WHERE NOT (po)-[:HAS_WAREHOUSE_DELIVERY]->()        // We only want to receive the products for the PO's that have not been received yet (no Warehouse Delivery yet)
WITH wc, po, rfq ORDER BY po.PONumber LIMIT 5       // v2.3.1: the LIMIT now counts whole POs, not PO lines, so no PO is half-received
MATCH (p)<-[poi:HAS_PO_ITEM]-(po)-[:HAS_APPROVED_RFQ]->(rfq)-[rfi:HAS_RFQ_ITEM]->(p)-[:HAS_INVENTORY_LEVEL]->(inv), (p)-[:HAS_SUPPLY_ORDER]->(suo)
WHERE poi.POqt = rfi.RFQqt
MERGE (po)-[:HAS_WAREHOUSE_DELIVERY {Date:datetime(), Source:"simulation", Comment:"The products have been received as per PO at the Warehouse and the Inventory Levels have been updated accordingly."}]->(wc)  // We connect the PO to the Warehouse Clerk that received the products and updated the Inventory Levels
SET  inv.UnitsInStock = inv.UnitsInStock + rfi.RFQqt,  // We update the Inventory Level to reflect the received products
     suo.UnitsOnOrder = suo.UnitsOnOrder - rfi.RFQqt;  // We update the Supply Order status to reflect the received products 



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **PO Payment and Closure by Finance**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//


// Next, Finance will Pay and close the PO and move it to the Closed state on both the Procurement and Supplier perspectives.
// We will pay and close 4 PO's and leave a few pending payment so we can query them later and see that they are pending payment.
MATCH (f:Employee)<-[:IS_ACTIVE_ROLE]-(ro:RolE {Title:"Finance"}), 
(cpo)<-[:HAS_CLOSED_PO_STATE]-(:PoS)-[:HAS_SUBMITTED_PO_STATE]->(:SubmittedPoS)-[r1]->(po:PurchaseOrder)-[:HAS_WAREHOUSE_DELIVERY]->(wc:Employee), 
(po)<-[r2:IS_SUPPLIER_OPEN_PO_STATE]-()<-[]-(su:Supplier)-[:HAS_SUPPLIER_CLOSED_POS]->(scp)
WITH r1, r2, cpo, scp, f, po ORDER BY po.PONumber LIMIT 4
MERGE (po)-[:HAS_FINANCE_PAYMENT {Date:datetime(), Source:"simulation", Comment:"The PO has been paid by Finance and the PO is now closed."}]->(f)  // We connect the PO to the Finance employee that paid the PO and closed it
MERGE (cpo)-[:IS_CLOSED_PO_STATE {Date:datetime(), Comment:"The PO has been paid by Finance and the PO is now closed."}]->(po)  // We connect the PO to the Closed state on the Procurement perspective
MERGE (scp)-[:HAS_SUPPLIER_CLOSED_PO_STATE {Date:datetime(), Comment:"The PO has been paid by Finance and the PO is now closed."}]->(po)  // We connect the PO to the Closed state on the Supplier perspective
DELETE r1, r2;  // We remove the PO from the Submitted state on the Procurement perspective and from the Open state on the Supplier perspective



//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **Customer Order Fulfillment**
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//


// The Warehouse Clerk will fulfill Open Customer Orders that have sufficient stock for every Product line, ship them, and update the Inventory Levels accordingly. Orders missing stock for 
// one or more Products are skipped and remain Open, pending restock -- we don't want to fulfill a partial Order or push Inventory negative.

// Select the Warehouse Clerk and a Shipper who will handle this batch of fulfillments.
// (Same disconnected-pattern Cartesian product warning noted earlier in the script -- harmless here since we cap it to one Employee and one Shipper via ORDER BY rand() LIMIT 1.)
MATCH (wc:Employee)<-[:IS_ACTIVE_ROLE]-(:RolE {Title:"WarehouseClerk"}), (s:Shipper)<-[:HAS_SHIPPER]-(si:ShipInfo)
WITH wc, si, s ORDER BY rand() LIMIT 1

// Find the oldest Open Order where every line currently has sufficient stock (grouped by Order).
MATCH (op:OrderStatusOpeN {Status:"Open"})-[r:IS_OPEN_ORDER_STATE]->(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel)
WITH wc, si, s, op, o, r,
     count(details)                                                        AS TotalLines,
     sum(CASE WHEN inv.UnitsInStock > details.Quantity THEN 1 ELSE 0 END) AS LinesWithStock
WHERE TotalLines = LinesWithStock
WITH wc, si, s, op, o, r
ORDER BY o.OrderDate
LIMIT 1

// Re-collect this order's lines as one list, so shipment creation happens once — not once per line.
MATCH (o)-[details:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel)
WITH wc, si, s, op, o, r, collect({details: details, inv: inv}) AS lines

MATCH (a)<-[:HAS_CUSTOMER_ADDRESS]-(:Customer)<-[:HAS_ORDER_CUSTOMER]-(o)
MATCH (f:OrderStatusFulfilleD {Status:"Fulfilled"})
CREATE (i:ShipInfo {ShippmentID:"SH-"+randomUUID(), ShippedDate:datetime(), ShipName:si.ShipName, Freight:round(rand()*100, 2)}),
       (o)-[:HAS_SHIPMENT_INFO]->(i),
       (i)-[:HAS_SHIPPER]->(s),
       (i)-[:HAS_SHIPMENT_ADDRESS]->(a),
       (f)-[:IS_FULFILLED_ORDER_STATE {FulfillDate: datetime()}]->(o),
       (o)-[:HAS_WAREHOUSE_FULFILLMENT {Date:datetime(), Source:"simulation", Comment:"Order picked, packed, and shipped by the Warehouse Clerk."}]->(wc)
DELETE r
WITH o, lines
UNWIND lines AS x
  SET x.inv.UnitsInStock = x.inv.UnitsInStock - x.details.Quantity,
      x.inv.LastUpdate = datetime()
RETURN DISTINCT o.OrderID AS OrderID;


// ###### Run the **Inventory Level Report** ######  
// You will see how the Inventory Level changes after the Order Fulfillment and the updated Supply Order status for the products.

//**************************************************************************************************************************************************************//
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//                                                And we conclude our 360-degree script initialization process!
// All initial data has been imported from the original NorthWind dataset; it has been normalized to fit this New Graph-Native Approach, and all Domain Collections have been created. 
// The new NorthWind Graph Data Model has been tested, and it is ready to be stressed  
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//**************************************************************************************************************************************************************//


// Now, get the Python script NorthwindPlus_Stress_Test.py and run it to simulate the creation of new Orders, PO and RFQ Vetting, Supplier restock, Order Fulfillment, and Inventory Updates.

// The loops are the following: 

// python NorthwindPlus_Stress_Test.py --loop customer-order --rate 6 & 

  // To visualize on the Graph console the new Orders that were created and fulfilled today.
  MATCH (superset:OrderS)-[edge]->(os)
  OPTIONAL MATCH path = (os)-[]->(o:Order)
   WHERE duration.inDays(o.OrderDate, datetime()).days = 0
   RETURN superset, edge, os, path;

// python NorthwindPlus_Stress_Test.py --loop po-creation --rate 2 &
// python NorthwindPlus_Stress_Test.py --loop po-vetting --rate 4 &

  // To visualize in the Graph console the new POs that were created, approved, submitted, and closed today.
  MATCH (superset:PoS)-[edge]->(collection)
  OPTIONAL MATCH path = (collection)-[]->(po:PurchaseOrder)
   WHERE duration.inDays(po.PODate, datetime()).days = 0
   RETURN superset, edge, collection, path; 

// python NorthwindPlus_Stress_Test.py --loop rfq-vetting --rate 4 &
// python NorthwindPlus_Stress_Test.py --loop warehouse-finance --rate 4 &
// python NorthwindPlus_Stress_Test.py --loop order-fulfillment --rate 4 &


// NOTE:   --rate is executions per minute. Adjust them as you like. 
// For instance, for PO creation, a longer interval might make more sense (e.g., 0.1 = every 10 minutes) so you don't get PO's ordering small quantities of products 


// STEPS to run them (presuming you have Python installed):

// 1) Set up your Neo4j Aura Database instance, if you don't have one yet. Retrieve the Aura instance credentials: 
//    NEO4J_URI=
//    NEO4J_USERNAME= 
//    NEO4J_PASSWORD= 
//    NEO4J_DATABASE= 

// 2) Update the PySetup.bat file provided with the Neo4j Cedentials (Optionally, you can change the Loop --rate from the default provided  )
// 3) Open the Command Line Interface (CLI) 
// 4) Install the Neo4j interface (if you haven't done so):  pip install neo4j
// 5) Run the PySetup.bat batch file - This will set up the proper environment variables and open 6 different windows
// 6) Arrange the 6 windows so you can see all separately
// 7) Start each independent Loop by pressing ENTER (Press Ctrl+C to STOP the Loop at any moment and wait for it to end)   


// As the Loops run independently, go to the Neo4j Query Console and run some queries
// ###### Run the **Inventory Level Report** ######  
// You will see how the Inventory Levels change as the loops run.

// This will create a continuous stream of new Orders, PO and RFQ Vetting, Supplier restock, Order Fulfillment, and Inventory Updates. 
// You can play with the rates of each loop to simulate different scenarios and see how the system behaves under different loads.
// Practice your Cypher skills and try to extract insights from the data. You can also try creating your own queries and see how they perform on the NorthWind Graph Data Model (in real time!!!).

// Isn't that amazing?!?!

// Feel free to extend the Model and add additional context/semantic/knowledge layers. 
// A good example is the recommendation engine below; it adds a new layer of context to the model. It can be used to recommend products to customers based on their purchase history and the purchase histories of other customers.
// It does not affect the core model and can be added as a new layer of context/semantics/knowledge to the model. 
// Like that one, you can add as many layers of context/semantics as you want to the model and create a rich and complex graph data model that can be used to extract insights and make better decisions. In real-time!! 
// It is a dynamic and ever-changing environment that you can keep querying and adjusting.


// Notice that by the end of this script, the proportion of nodes to relationships (edges) is roughly 1:3.46, which is a significant characteristic of this graph model.
// If we create another 50 customer orders, the proportion of nodes to relationships (edges) will roughly grow to 1:3.58.
// The model grows in "knowledge" more than "data", as the relationships between the nodes represent the knowledge.
// As you keep running the script and creating new Orders, PO and RFQ Vetting, Supplier restock, Order Fulfillment, and Inventory Updates, etc., you will see how the graph grows mostly on the relationships 
// (edges) than on the nodes themselves. The only nodes that will grow in number are the Customer Orders, PurchaseOrder, and RFQ. The rest of the nodes will remain the same. 
// If you add additional context layers, you will likely add more "knowledge" to the model.

// Now ask yourself, what if your business was running on a Graph Database and you could query it in real-time to extract insights and make better decisions without having to wait
// for batch processing jobs or complex and expensive ETL pipelines to run to only then query the data to extract insights and make better decisions.
// Look at the Python code to see how it creates new Orders, PO and RFQ Vetting, Supplier restock, Order Fulfillment, and Inventory Updates in real time with minimal coding.
// The Python code is mostly scaffolding to orchestrate Cypher commands and simulate what humans or AI Agents would do. 
// Think of all the possibilities to introduce AI Agents to automate parts of the process, all within a controlled and governed Ontology setting the guardrails 
// so AI does not go rogue and make decisions that are not aligned with the business goals and objectives. 
// You could even have a library of pre-validated Cypher commands for each business function and have your AI Agents pick from them rather than giving them freedom to build their own without your validation.  
// And here is the interesting part: If you provide your AI with this Script, plus the companion RDF and GRAPH TYPE files, your AI will help you create the Cypher commands for you to validate, tweak, or perfect. 

// THIS IS THE FUTURE OF AI-ENABLED BUSINESS APPLICATIONS AND DATA MANAGEMENT, AND IT IS HAPPENING NOW!!!!!!

//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//


//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// Recommendation Engine based on the Neo4j NorthWind Recommendation Engine GraphGist, adapted for the NorthWind Application Graph Data Model (and Cypher Version 5).
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//


// Collaborative Filtering - Product Ratings by Customers 
// Collaborative Filtering is a technique used by recommendation engines to recommend content based on feedback from other Customers. 
// To do this, we can use the k-NN (k-nearest neighbors) algorithm. k-NN works by grouping items based on their similarity to each other. 
// In our case, the similarity is based on ratings between two Customers for a Product. 
// As a real-world example, this is how sites like Netflix can make recommendations based on ratings given to shows you have already watched.

// The first thing we need to do to make this model work is create some "rating relationships". 
// For now, let's create a score between 0 and 1 for each Product based on the number of times a Customer has purchased that Product.

MATCH (c:Customer)<-[:HAS_ORDER_CUSTOMER]-(o:Order)-[:HAS_ORDER_PRODUCT]->(p:Product)
WITH c, count(p) AS Total
MATCH (c)<-[:HAS_ORDER_CUSTOMER]-(o:Order)-[:HAS_ORDER_PRODUCT]->(p:Product)
WITH c, Total,p, count(o)*1.0 AS Orders
MERGE (c)-[rated:RATED]->(p)
ON CREATE SET rated.Rating = Orders/Total
ON MATCH SET rated.Rating = Orders/Total
WITH c.CompanyName AS Company, p.ProductName AS Product, Orders, Total, rated.Rating AS Rating
ORDER BY Rating DESC
RETURN Company, Product, Orders, Total, Rating LIMIT 10; 

// Now that we have ratings between Customers and Products, we can start finding similarities between Customers based on their ratings.

// View a Customer's Ratings
MATCH (me:Customer)-[r:RATED]->(p:Product)
WHERE me.CustomerID = 'ANTON'
RETURN p.ProductName, r.Rating limit 10;

// View a Customer's Ratings Compared with Other Customers
MATCH (c1:Customer {CustomerID:'ANTON'})-[r1:RATED]->(p:Product)<-[r2:RATED]-(c2:Customer)
RETURN c1.CustomerID, c2.CustomerID, p.ProductName, r1.Rating, r2.Rating,
CASE WHEN r1.Rating-r2.Rating < 0 THEN -(r1.Rating-r2.Rating) ELSE r1.Rating-r2.Rating END as difference
ORDER BY difference ASC
LIMIT 15; 

// Now we can calculate the similarity between Customers based on their ratings using Cosine Similarity.
// We can create a similarity score between two Customers using Cosine Similarity.  
MATCH (c1:Customer)-[r1:RATED]->(p:Product)<-[r2:RATED]-(c2:Customer)
WITH
	SUM(r1.Rating*r2.Rating) as dot_product,
	SQRT( REDUCE(x=0.0, a IN COLLECT(r1.Rating) | x + a^2) ) as r1_length,
	SQRT( REDUCE(y=0.0, b IN COLLECT(r2.Rating) | y + b^2) ) as r2_length,
	c1,c2
MERGE (c1)-[s:SIMILARITY]-(c2)
SET s.Similarity = dot_product / (r1_length * r2_length); 

// Now we can use the similarity scores to recommend Products to Customers based on what similar Customers have rated highly.
MATCH (me:Customer)-[r:SIMILARITY]->(them)
WHERE me.CustomerID='ANTON'
RETURN me.CompanyName, them.CompanyName, r.Similarity
ORDER BY r.Similarity DESC limit 10;

// Finally, we can use the similarity scores to recommend Products to a Customer based on what similar Customers have rated highly.
MATCH (me:Customer)-[:SIMILARITY]->(c:Customer)-[r:RATED]->(p:Product)
WHERE me.CustomerID = 'ANTON' and NOT ( (me)-[:RATED*1..2]->(p:Product) )
WITH p, COLLECT(r.Rating)[0..1] as Ratings, collect(c.CompanyName)[0..1] as Customers
WITH p, Customers, round(REDUCE(s=0,i in Ratings | s+i) / size(Ratings), 5)  as Recommendation
ORDER BY Recommendation DESC
RETURN p.ProductName, Customers, Recommendation LIMIT 25;




//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **Approval Policy Change**  (v2.3.2) -- run these while the Python loops run
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// The L1/L2/L3 approval bands live on RolE.ApprovalBase/ApprovalLimit, and every vetting query (in this script and in the Python loops) reads them at
// execution time. Changing them changes how the next PO is vetted -- no code change, no restart. That makes them a business rule that an authorized person
// (or an AI agent acting on their behalf) can change while the simulation runs.
//
// Rules the change command enforces:
//   - Only an Employee with an active ProcurementPolicyAdmin role can change the bands. This is checked in the Graph, in the same transaction.
//   - The three bands are changed together, never one at a time. Each level's ApprovalBase is the limit of the level below (v2.3.3: no + 0.01), so no
//     gap opens between levels. A gap leaves POs stuck: e.g. lowering L1's limit to 3000 while L2's base stays at 5000.01 means a 4000 PO is passed up by L1
//     but matches no L2 action, and stays in NewPoS forever (it was never rejected, so resubmission can't rescue it either).
//   - Limits must be positive and increasing (L1 < L2 < L3). If any check fails, the command matches nothing and writes nothing.
//   - The Rules text is rewritten with the new values, so it never contradicts ApprovalBase/ApprovalLimit (people and AI agents read it).
//   - Every change creates a PolicyChange node (before/after limits, justification, timestamp) connected to the requester and to the three RolE nodes.
//     Nodes are never deleted, so the full history of the approval policy stays in the Graph.
//
// RolE is already one of the declared exceptions to the Read-Only Nodes principle (see the note where the Procurement Roles are created): its approval values
// are part of the Role definition. The PolicyChange node is what keeps that SET traceable.
//
// v2.3.3: the bands are contiguous. A level approves ApprovalBase < cost <= ApprovalLimit, passes up cost > ApprovalLimit, and the next level's
// ApprovalBase is that same limit, so every cost up to the L3 limit has exactly one path. (Before v2.3.3, a cost exactly on a limit, or inside the 0.01
// gap between levels, matched no approval action.)
//
// Set the parameters first (Aura Query console / Neo4j Browser), then run the preview and the change. The values below are an example;
// to restore the original bands use 5000.00, 12500.00 and 500000.00.
// :param requesterId => "25";
// :param l1Limit => 8000.00;
// :param l2Limit => 20000.00;
// :param l3Limit => 500000.00;
// :param justification => "Speed up vetting during the quarter-end restock.";

// Preview (read-only) -- how the current and the proposed bands route the POs awaiting vetting right now (final approval level by PO cost).
// POs an approver has already passed up keep that vetting; this shows where each PO's cost falls, not a guaranteed outcome.
MATCH (:NewPoS {Name:"NewPoS"})-[]->(po:PurchaseOrder)-[id:HAS_PO_ITEM]->(i:Product)
WITH po, SUM(id.POqt * (i.UnitPrice * id.POPriceDiscount)) AS POCost
MATCH (l1:RolE {Title:"Level1Approver"}), (l2:RolE {Title:"Level2Approver"}), (l3:RolE {Title:"Level3Approver"})
WITH po, POCost,
     CASE WHEN POCost <= l1.ApprovalLimit THEN "L1" WHEN POCost <= l2.ApprovalLimit THEN "L2" WHEN POCost <= l3.ApprovalLimit THEN "L3" ELSE "None (above L3 limit)" END AS CurrentFinalLevel,
     CASE WHEN POCost <= $l1Limit THEN "L1" WHEN POCost <= $l2Limit THEN "L2" WHEN POCost <= $l3Limit THEN "L3" ELSE "None (above L3 limit)" END AS ProposedFinalLevel
RETURN CurrentFinalLevel, ProposedFinalLevel, count(po) AS PendingPOs, round(sum(POCost), 2) AS TotalValue
ORDER BY CurrentFinalLevel, ProposedFinalLevel;

// Change the approval bands (governed). Returns one row if the change was applied, no rows if the requester lacks the role or the limits are invalid.
MATCH (:RolE {Title:"ProcurementPolicyAdmin"})-[ar:IS_ACTIVE_ROLE]->(req:Employee {EmployeeID:$requesterId})
WHERE ar.EndDate IS NULL
MATCH (l1:RolE {Title:"Level1Approver"}), (l2:RolE {Title:"Level2Approver"}), (l3:RolE {Title:"Level3Approver"})
WHERE 0 < $l1Limit AND $l1Limit < $l2Limit AND $l2Limit < $l3Limit
CALL apoc.lock.nodes([l1, l2, l3])          // serialize concurrent policy changes so each one records the true "before" values
CREATE (pc:PolicyChange {
    PolicyChangeID: "PC-" + left(randomUUID(), 5) + right(randomUUID(), 5),
    Date: datetime(),
    Justification: $justification,
    L1LimitBefore: l1.ApprovalLimit, L2LimitBefore: l2.ApprovalLimit, L3LimitBefore: l3.ApprovalLimit,
    L1LimitAfter: toFloat($l1Limit), L2LimitAfter: toFloat($l2Limit), L3LimitAfter: toFloat($l3Limit)
})-[:REQUESTED_BY]->(req)
SET l1.ApprovalLimit = toFloat($l1Limit),
    l1.Rules = "Approves PO with a Budget above 0.00 and up to " + toString(toFloat($l1Limit)),
    l2.ApprovalBase  = toFloat($l1Limit),
    l2.ApprovalLimit = toFloat($l2Limit),
    l2.Rules = "Approves PO with a Budget above " + toString(toFloat($l1Limit)) + " and up to " + toString(toFloat($l2Limit)),
    l3.ApprovalBase  = toFloat($l2Limit),
    l3.ApprovalLimit = toFloat($l3Limit),
    l3.Rules = "Approves PO with a Budget above " + toString(toFloat($l2Limit)) + " and up to " + toString(toFloat($l3Limit))
WITH pc, [l1, l2, l3] AS roles
UNWIND roles AS r
CREATE (pc)-[:CHANGED_ROLE]->(r)
RETURN DISTINCT pc.PolicyChangeID AS PolicyChangeID,
       [pc.L1LimitBefore, pc.L2LimitBefore, pc.L3LimitBefore] AS LimitsBefore,
       [pc.L1LimitAfter, pc.L2LimitAfter, pc.L3LimitAfter] AS LimitsAfter;

// Approval Policy history -- who changed the approval bands, when, why, and from what to what.
MATCH (pc:PolicyChange)-[:REQUESTED_BY]->(e:Employee)-[:HAS_PERSON]->(p:Person)
RETURN pc.PolicyChangeID, pc.Date, p.FirstName + " " + p.LastName AS RequestedBy, pc.Justification,
       [pc.L1LimitBefore, pc.L2LimitBefore, pc.L3LimitBefore] AS LimitsBefore,
       [pc.L1LimitAfter, pc.L2LimitAfter, pc.L3LimitAfter] AS LimitsAfter
ORDER BY pc.Date DESC;


//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// **Procurement Assistant**  (v2.3.3) -- PO creation, resubmission and cancellation by a person, recommended by the relate AI agent
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// v2.3.3 moves two jobs from the Python loops to a Procurement Assistant working with the agent: creating POs (the po-creation loop is stopped) and
// resubmitting rejected POs (the po-vetting loop runs with --no-resubmit). The agent recommends with the same rules the loops used; the person accepts
// all, some, or changes quantities, gives one justification per PO, and confirms. Rejected POs that shouldn't be resubmitted can be cancelled.
//
// Rules the three commands below enforce, in the same transaction:
//   - Only an Employee with an active "Procurement Assistant" role can run them. A justification is required. $source says which front end the
//     person used: "agent" (the AI agent) or "ui" (the web UI); any other value writes nothing.
//   - Each product is locked, and what's already pending is recomputed: a line whose product no longer needs restocking (for example, another PO was
//     created since the recommendation) is left out rather than ordered twice. The caller compares the lines written with the lines asked for.
//   - The Supplier must supply each product, the product must be available, and each quantity must be a whole number above 0.
//   - PO_CREATED_BY records Date, Justification and Source; HAS_PO_ITEM records RecommendedQt (what was recommended) next to POqt.
//
// :param requesterId => "16";
// :param supplierId => "1";
// :param items => [{productId: "1", qty: 60, recommendedQt: 60}];
// :param justification => "Restock ahead of open customer orders.";
// :param rejectedPO => "PO-xxxxxxxxxx";
// :param source => "agent";

// Restock recommendation -- available products that need a new PO, grouped by Supplier, with the recommended quantity, estimated cost and the approval level it will need.
// What needs restocking: same rule and quantity formula as the po-creation loop -- effective stock (in stock + on active POs - promised to open customer orders) near the restock threshold.
MATCH (s:Supplier)-[:SUPPLIES]->(p:Product)<-[:IS_AVAILABLE_PRODUCT]-(:ProductStatusAvailablE),
      (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
OPTIONAL MATCH (p)<-[poi:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH s, p, r, i, sum(coalesce(poi.POqt, 0)) AS pending
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH s, p, r, i, pending, sum(coalesce(op.Quantity, 0)) AS openQty
WHERE i.UnitsInStock + pending - openQty - (r.StockThreshold * 0.5) <= r.StockThreshold
WITH s, p, r, i, pending, openQty, toInteger(r.StockThreshold - (i.UnitsInStock + pending - openQty) + r.StockThreshold * 2) AS qty
WHERE qty > 0
WITH s, collect({ProductID: p.ProductID, Product: p.ProductName, UnitsInStock: i.UnitsInStock, OnActivePOs: pending, OpenOrderQty: openQty,
                 StockThreshold: r.StockThreshold, RecommendedQt: qty, UnitCost: round(p.UnitPrice * 0.7, 2), LineCost: round(qty * p.UnitPrice * 0.7, 2)}) AS Lines
WITH s, Lines, reduce(c = 0.0, l IN Lines | c + l.LineCost) AS cost
MATCH (l1:RolE {Title:"Level1Approver"}), (l2:RolE {Title:"Level2Approver"}), (l3:RolE {Title:"Level3Approver"})
RETURN s.SupplierID AS SupplierID, s.CompanyName AS Supplier, Lines, round(cost, 2) AS EstimatedCost,
       CASE WHEN cost <= l1.ApprovalLimit THEN "L1" WHEN cost <= l2.ApprovalLimit THEN "L2" WHEN cost <= l3.ApprovalLimit THEN "L3"
            ELSE "above the L3 limit: no level can approve it" END AS ApprovalLevelNeeded
ORDER BY SupplierID;

// Resubmission recommendation -- rejected POs not yet resubmitted or cancelled: who raised them, who rejected them and why, and what is still needed now.
// Same rule and quantity formula as the loops' po_resubmit action. A PO with nothing still needed is a candidate for cancelling.
// One shared queue: any Procurement Assistant may resubmit or cancel any rejected PO, whoever raised it (RaisedBy says who did).
MATCH (:RejectedPoS)-[rs:IS_REJECTED_PO_STATE]->(rpo:PurchaseOrder)-[:PO_FOR_SUPPLIER]->(s:Supplier)
WHERE NOT ()-[:HAS_PREVIOUS_PO]->(rpo)
OPTIONAL MATCH (rpo)-[rej:HAS_L1_PO_REJECTION|HAS_L2_PO_REJECTION|HAS_L3_PO_REJECTION]->(:Employee)-[:HAS_PERSON]->(rp:Person)
WITH rpo, s, rs, collect({Level: substring(type(rej), 4, 2), RejectedBy: rp.FirstName + " " + rp.LastName, Comment: rej.Comment})[0] AS Rejection
OPTIONAL MATCH (rpo)-[cb:PO_CREATED_BY]->(ce:Employee)-[:HAS_PERSON]->(cp:Person)
WITH rpo, s, rs, Rejection,
     collect(CASE WHEN ce IS NULL THEN null ELSE {EmployeeID: ce.EmployeeID, Name: cp.FirstName + " " + cp.LastName, Source: cb.Source} END)[0] AS RaisedBy
MATCH (rpo)-[oi:HAS_PO_ITEM]->(p:Product)
OPTIONAL MATCH (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
OPTIONAL MATCH (p)<-[poi:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH rpo, s, rs, Rejection, RaisedBy, oi, p, r, i, sum(coalesce(poi.POqt, 0)) AS pending
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH rpo, s, rs, Rejection, RaisedBy, oi, p, r, i, pending, sum(coalesce(op.Quantity, 0)) AS openQty,
     EXISTS { (p)<-[:IS_AVAILABLE_PRODUCT]-(:ProductStatusAvailablE) } AND EXISTS { (s)-[:SUPPLIES]->(p) } AS orderable
WITH rpo, s, rs, Rejection, RaisedBy, oi, p, r, i, pending, openQty, orderable,
     CASE WHEN orderable AND i.UnitsInStock + pending - openQty - (r.StockThreshold * 0.5) <= r.StockThreshold
          THEN toInteger(r.StockThreshold - (i.UnitsInStock + pending - openQty) + r.StockThreshold / 2) ELSE 0 END AS rec
WITH rpo, s, rs, Rejection, RaisedBy, p, oi, i, r, pending, openQty, orderable, CASE WHEN rec > 0 THEN rec ELSE 0 END AS qty
WITH rpo, s, rs, Rejection, RaisedBy,
     collect({ProductID: p.ProductID, Product: p.ProductName, RejectedQt: oi.POqt, UnitsInStock: i.UnitsInStock, OnActivePOs: pending,
              OpenOrderQty: openQty, StockThreshold: r.StockThreshold, Orderable: orderable, RecommendedQt: qty,
              LineCost: round(qty * p.UnitPrice * 0.7, 2)}) AS Lines
WITH rpo, s, rs, Rejection, RaisedBy, Lines, reduce(c = 0.0, l IN Lines | c + l.LineCost) AS cost
MATCH (l1:RolE {Title:"Level1Approver"}), (l2:RolE {Title:"Level2Approver"}), (l3:RolE {Title:"Level3Approver"})
RETURN rpo.PONumber AS RejectedPO, toString(rs.Date) AS RejectedOn, s.SupplierID AS SupplierID, s.CompanyName AS Supplier, RaisedBy, Rejection, Lines,
       round(cost, 2) AS EstimatedCost,
       CASE WHEN cost = 0 THEN "nothing is still needed: a candidate for cancelling" WHEN cost <= l1.ApprovalLimit THEN "L1"
            WHEN cost <= l2.ApprovalLimit THEN "L2" WHEN cost <= l3.ApprovalLimit THEN "L3" ELSE "above the L3 limit: no level can approve it" END AS ApprovalLevelNeeded
ORDER BY RejectedOn;

// Create a Purchase Order (governed). One PO for one Supplier. Returns the new PO and the products written; no rows if the requester lacks the role,
// the justification is empty, or no line is still needed.
MATCH (:RolE {Title:"Procurement Assistant"})-[ar:IS_ACTIVE_ROLE]->(e:Employee {EmployeeID:$requesterId})
WHERE ar.EndDate IS NULL AND trim(coalesce($justification, "")) <> "" AND $source IN ["agent", "ui"]
MATCH (s:Supplier {SupplierID:$supplierId}), (n:NewPoS {Name:"NewPoS"})
UNWIND $items AS item
MATCH (s)-[:SUPPLIES]->(p:Product {ProductID:item.productId})<-[:IS_AVAILABLE_PRODUCT]-(:ProductStatusAvailablE),
      (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
WHERE item.qty = toInteger(item.qty) AND item.qty > 0
CALL apoc.lock.nodes([p])          // two assistants (or an assistant and a loop) can't order the same need twice
OPTIONAL MATCH (p)<-[poi:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH e, s, n, item, p, r, i, sum(coalesce(poi.POqt, 0)) AS pending
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH e, s, n, item, p, r, i, pending, sum(coalesce(op.Quantity, 0)) AS openQty
WHERE i.UnitsInStock + pending - openQty - (r.StockThreshold * 0.5) <= r.StockThreshold
WITH e, s, n, collect({p: p, qty: toInteger(item.qty), rec: item.recommendedQt}) AS lines
WHERE size(lines) > 0
CREATE (n)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder {PONumber: "PO-" + left(randomUUID(), 5) + right(randomUUID(), 5), PODate: datetime()})
CREATE (po)-[:PO_FOR_SUPPLIER]->(s)
CREATE (po)-[:PO_CREATED_BY {Date: datetime(), Justification: $justification, Source: $source}]->(e)
WITH po, lines
UNWIND lines AS l
WITH po, l, l.p AS p
CREATE (po)-[:HAS_PO_ITEM {POqt: l.qty, RecommendedQt: l.rec, POPriceDiscount: 0.7}]->(p)
RETURN po.PONumber AS PONumber, collect(p.ProductID) AS ProductIDs, round(sum(l.qty * p.UnitPrice * 0.7), 2) AS EstimatedCost;

// Resubmit a rejected Purchase Order (governed). A new PO for the same Supplier, pointing back to the rejected one with HAS_PREVIOUS_PO.
// Only products on the rejected PO that are still needed; no rows if the PO isn't rejected, was already resubmitted, or nothing is still needed.
MATCH (:RolE {Title:"Procurement Assistant"})-[ar:IS_ACTIVE_ROLE]->(e:Employee {EmployeeID:$requesterId})
WHERE ar.EndDate IS NULL AND trim(coalesce($justification, "")) <> "" AND $source IN ["agent", "ui"]
MATCH (:RejectedPoS)-[:IS_REJECTED_PO_STATE]->(rpo:PurchaseOrder {PONumber:$rejectedPO})-[:PO_FOR_SUPPLIER]->(s:Supplier), (n:NewPoS {Name:"NewPoS"})
CALL apoc.lock.nodes([rpo])        // one resubmission per rejected PO
WITH e, rpo, s, n
WHERE NOT ()-[:HAS_PREVIOUS_PO]->(rpo)
UNWIND $items AS item
MATCH (rpo)-[:HAS_PO_ITEM]->(p:Product {ProductID:item.productId})<-[:SUPPLIES]-(s),
      (p)<-[:IS_AVAILABLE_PRODUCT]-(:ProductStatusAvailablE),
      (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
WHERE item.qty = toInteger(item.qty) AND item.qty > 0
CALL apoc.lock.nodes([p])
OPTIONAL MATCH (p)<-[poi:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH e, rpo, s, n, item, p, r, i, sum(coalesce(poi.POqt, 0)) AS pending
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH e, rpo, s, n, item, p, r, i, pending, sum(coalesce(op.Quantity, 0)) AS openQty
WHERE i.UnitsInStock + pending - openQty - (r.StockThreshold * 0.5) <= r.StockThreshold
WITH e, rpo, s, n, collect({p: p, qty: toInteger(item.qty), rec: item.recommendedQt}) AS lines
WHERE size(lines) > 0
CREATE (n)-[:IS_NEW_PO_STATE]->(po:PurchaseOrder {PONumber: "PO-" + left(randomUUID(), 5) + right(randomUUID(), 5), PODate: datetime()})
CREATE (po)-[:PO_FOR_SUPPLIER]->(s)
CREATE (po)-[:PO_CREATED_BY {Date: datetime(), Justification: $justification, Source: $source}]->(e)
CREATE (po)-[:HAS_PREVIOUS_PO {Resubmission_Justification: $justification, Date: datetime(), Source: $source}]->(rpo)
WITH po, rpo, lines
UNWIND lines AS l
WITH po, rpo, l, l.p AS p
CREATE (po)-[:HAS_PO_ITEM {POqt: l.qty, RecommendedQt: l.rec, POPriceDiscount: 0.7}]->(p)
RETURN po.PONumber AS PONumber, rpo.PONumber AS ResubmittedFrom, collect(p.ProductID) AS ProductIDs, round(sum(l.qty * p.UnitPrice * 0.7), 2) AS EstimatedCost;

// Cancel a rejected Purchase Order (governed). Moves it from RejectedPoS to CancelledPoS, with the reason; the rejection stays as history.
// No rows if the requester lacks the role, the justification is empty, or the PO isn't rejected or was already resubmitted.
MATCH (:RolE {Title:"Procurement Assistant"})-[ar:IS_ACTIVE_ROLE]->(e:Employee {EmployeeID:$requesterId})
WHERE ar.EndDate IS NULL AND trim(coalesce($justification, "")) <> "" AND $source IN ["agent", "ui"]
MATCH (:RejectedPoS)-[rs:IS_REJECTED_PO_STATE]->(rpo:PurchaseOrder {PONumber:$rejectedPO}), (c:CancelledPoS {Name:"CancelledPoS"})
WHERE NOT ()-[:HAS_PREVIOUS_PO]->(rpo)
CALL apoc.lock.nodes([rpo])
CREATE (c)-[:IS_CANCELLED_PO_STATE {Date: datetime(), Comment: $justification}]->(rpo)
CREATE (rpo)-[:PO_CANCELLED_BY {Date: datetime(), Justification: $justification, Source: $source}]->(e)
DELETE rs
RETURN rpo.PONumber AS CancelledPO;

// Procurement Assistant decisions -- POs created, resubmitted or cancelled by a person through the agent or the web UI: who, when, why, which front end, and where the person changed the recommendation.
MATCH (po:PurchaseOrder)-[d:PO_CREATED_BY|PO_CANCELLED_BY]->(e:Employee)-[:HAS_PERSON]->(pe:Person)
WHERE d.Source IN ["agent", "ui"]
OPTIONAL MATCH (po)-[it:HAS_PO_ITEM]->(p:Product)
WITH po, d, pe, collect(CASE WHEN type(d) = "PO_CREATED_BY" THEN {Product: p.ProductName, Ordered: it.POqt, Recommended: it.RecommendedQt} END) AS Lines
OPTIONAL MATCH (po)-[:HAS_PREVIOUS_PO]->(prev:PurchaseOrder)
RETURN po.PONumber AS PONumber, d.Source AS Source, CASE WHEN type(d) = "PO_CANCELLED_BY" THEN "cancelled" WHEN prev IS NOT NULL THEN "resubmitted" ELSE "created" END AS Action,
       prev.PONumber AS ResubmittedFrom, pe.FirstName + " " + pe.LastName AS By, toString(d.Date) AS Date, d.Justification AS Justification,
       [l IN Lines WHERE l.Recommended IS NULL OR l.Ordered <> l.Recommended] AS ChangedLines,
       [(po)-[:PRIORITY_FOR]->(o:Order) | o.OrderID] AS PriorityFor
ORDER BY Date DESC;

// :param hours => 24;
// PO activity by front end -- how many POs the simulation, the AI agent and the web UI created, resubmitted and cancelled in the last $hours hours.
MATCH (po:PurchaseOrder)-[d:PO_CREATED_BY|PO_CANCELLED_BY]->(:Employee)
WHERE d.Date >= datetime() - duration({hours: $hours})
OPTIONAL MATCH (po)-[:HAS_PREVIOUS_PO]->(prev:PurchaseOrder)
WITH coalesce(d.Source, "unknown") AS Source,
     CASE WHEN type(d) = "PO_CANCELLED_BY" THEN "cancelled" WHEN prev IS NOT NULL THEN "resubmitted" ELSE "created" END AS Action
RETURN Source, Action, count(*) AS POs
ORDER BY Source, Action;

// :param lines => [{productId: "1", qty: 55}];
// :param windowDays => 7;
// :param coverDays => 7;
// Recent demand for products -- units customers ordered in the last $windowDays days, the daily rate, and the days of stock a planned PO quantity covers; suggests the quantity that would cover $coverDays days.
// Demand counts every Customer Order (open or fulfilled) by OrderDate. The daily rate divides by the time the orders actually span (from the first
// order in the window to now, at least one hour), so a simulation that has run for a few hours isn't averaged over a week of nothing.
// Effective stock is the restock rule's: in stock + on active POs - promised to open customer orders. Advisory only: the person sets the quantity.
UNWIND $lines AS line
MATCH (p:Product {ProductID: line.productId})-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
OPTIONAL MATCH (p)<-[poi:HAS_PO_ITEM]-(activePO:PurchaseOrder) WHERE EXISTS { (activePO)<-[:IS_NEW_PO_STATE|IS_PRIORITY_PO_STATE|IS_APPROVED_PO_STATE|IS_SUBMITTED_PO_STATE]-() }
WITH line, p, i, sum(coalesce(poi.POqt, 0)) AS pending
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH line, p, i, pending, sum(coalesce(op.Quantity, 0)) AS openQty
OPTIONAL MATCH (o:Order)-[d:HAS_ORDER_PRODUCT]->(p)
WHERE o.OrderDate >= datetime() - duration({days: $windowDays})
WITH line, p, i, pending, openQty, count(o) AS orders, sum(coalesce(d.Quantity, 0)) AS units, min(o.OrderDate) AS firstOrder
WITH line, p, i.UnitsInStock + pending - openQty AS effective, orders, units,
     CASE WHEN firstOrder IS NULL THEN 0.0 ELSE toFloat(duration.inSeconds(firstOrder, datetime()).seconds) END AS spanSecs
WITH line, p, effective, orders, units, CASE WHEN spanSecs < 3600.0 THEN 3600.0 ELSE spanSecs END / 86400.0 AS spanDays
WITH line, p, effective, orders, units, spanDays, CASE WHEN units > 0 THEN units / spanDays ELSE 0.0 END AS perDay
RETURN p.ProductID AS ProductID, p.ProductName AS Product, orders AS Orders, units AS UnitsOrdered,
       CASE WHEN orders = 0 THEN 0.0 ELSE round(spanDays, 2) END AS DaysObserved, round(perDay, 1) AS UnitsPerDay, effective AS EffectiveStock, line.qty AS PlannedQt,
       round(p.UnitPrice * 0.7, 2) AS UnitCost,
       CASE WHEN perDay > 0 THEN round((effective + line.qty) / perDay, 1) END AS DaysOfCoverAfterPO,
       CASE WHEN perDay > 0 AND effective + line.qty < perDay * $coverDays
            THEN toInteger(ceil(perDay * $coverDays - effective)) END AS SuggestedQt
ORDER BY ProductID;

// :param windowDays => 3;
// :param stuckFactor => 3;
// :param maxOrders => 5;
// :param orderIdPrefix => "CO-";
// Stuck customer orders -- open Customer Orders waiting more than $stuckFactor times the median time to ship (orders fulfilled in the last $windowDays days), with at least one line short of stock; oldest first.
// The fulfillment loop ships the oldest open order whose every line is in stock, so a large order can wait behind a stream of small ones that ship
// first and use the stock up (starvation). As in the loop, a line is covered only when stock is strictly above the ordered quantity.
// Only orders whose OrderID starts with $orderIdPrefix count (the simulation's own orders, "CO-"): the imported historical orders are decades old,
// so they would make the median time to ship meaningless.
CALL () {
  MATCH (:OrderStatusFulfilleD)-[f:IS_FULFILLED_ORDER_STATE]->(o:Order)
  WHERE f.FulfillDate >= datetime() - duration({days: $windowDays}) AND o.OrderID STARTS WITH $orderIdPrefix
  RETURN percentileCont(duration.inSeconds(o.OrderDate, f.FulfillDate).seconds, 0.5) AS medianSecs
}
WITH medianSecs WHERE medianSecs IS NOT NULL
MATCH (:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE]->(o:Order)-[d:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
WHERE o.OrderID STARTS WITH $orderIdPrefix
WITH medianSecs, o, duration.inSeconds(o.OrderDate, datetime()).seconds AS ageSecs,
     collect({ProductID: p.ProductID, Product: p.ProductName, Ordered: d.Quantity, InStock: i.UnitsInStock,
              Short: i.UnitsInStock <= d.Quantity}) AS Lines,
     sum(d.Quantity * d.UnitPrice * (1 - d.Discount)) AS value
WHERE ageSecs > $stuckFactor * medianSecs AND any(l IN Lines WHERE l.Short)
OPTIONAL MATCH (o)-[:HAS_ORDER_CUSTOMER]->(c:Customer)
RETURN o.OrderID AS OrderID, c.CompanyName AS Customer, toString(o.OrderDate) AS OrderDate,
       o.RequiredDate < datetime() AS PastRequiredDate,
       round(ageSecs / 3600.0, 2) AS WaitingHours, round(medianSecs / 3600.0, 2) AS MedianShipHours,
       round($stuckFactor * medianSecs / 3600.0, 2) AS StuckAfterHours, round(value, 2) AS Value,
       size(Lines) AS LineCount, size([l IN Lines WHERE l.Short]) AS ShortLines, Lines
ORDER BY WaitingHours DESC, Value DESC
LIMIT $maxOrders;

// :param windowDays => 3;
// :param productIds => ["1"];
// :param orderIdPrefix => "CO-";
// Fulfillment pace -- over the last $windowDays days: Customer Orders shipped and received per hour, the median time to ship, the median PO lead time (created to warehouse delivery), units ordered per product, the lines of recent orders, and how much history that rests on.
// Rates divide by the time the events actually span (at least one hour), so a simulation that has run for a few hours isn't averaged over days.
// Orders shipped per hour counts every order (shipping an imported historical order uses the warehouse's capacity too); the median time to ship,
// orders received and the recent order lines count only orders whose OrderID starts with $orderIdPrefix.
CALL () {
  MATCH (:OrderStatusFulfilleD)-[f:IS_FULFILLED_ORDER_STATE]->(o:Order)
  WHERE f.FulfillDate >= datetime() - duration({days: $windowDays})
  RETURN count(o) AS shipped, count(CASE WHEN o.OrderID STARTS WITH $orderIdPrefix THEN 1 END) AS shippedOwn, min(f.FulfillDate) AS firstShip,
         percentileCont(CASE WHEN o.OrderID STARTS WITH $orderIdPrefix THEN duration.inSeconds(o.OrderDate, f.FulfillDate).seconds END, 0.5) AS medianShipSecs
}
CALL () {
  MATCH (o:Order) WHERE o.OrderDate >= datetime() - duration({days: $windowDays}) AND o.OrderID STARTS WITH $orderIdPrefix
  RETURN count(o) AS received, min(o.OrderDate) AS firstOrder
}
CALL () {
  MATCH (po:PurchaseOrder)-[w:HAS_WAREHOUSE_DELIVERY]->(:Employee)
  WHERE w.Date >= datetime() - duration({days: $windowDays}) AND po.PODate IS NOT NULL
  RETURN count(po) AS delivered, percentileCont(duration.inSeconds(po.PODate, w.Date).seconds, 0.5) AS leadSecs
}
CALL () {
  UNWIND $productIds AS pid
  MATCH (p:Product {ProductID: pid})
  OPTIONAL MATCH (o:Order)-[d:HAS_ORDER_PRODUCT]->(p)
  WHERE o.OrderDate >= datetime() - duration({days: $windowDays}) AND o.OrderID STARTS WITH $orderIdPrefix
  WITH p, sum(coalesce(d.Quantity, 0)) AS units
  RETURN collect({ProductID: p.ProductID, Product: p.ProductName, Units: units}) AS ProductUnits
}
CALL () {
  MATCH (o:Order) WHERE o.OrderDate >= datetime() - duration({days: $windowDays}) AND o.OrderID STARTS WITH $orderIdPrefix
  WITH o ORDER BY o.OrderDate DESC LIMIT 300
  MATCH (o)-[d:HAS_ORDER_PRODUCT]->(p:Product)
  WITH o, collect({ProductID: p.ProductID, Quantity: d.Quantity, UnitPrice: d.UnitPrice}) AS lines
  RETURN collect(lines) AS RecentOrders
}
WITH shipped, shippedOwn, received, delivered, medianShipSecs, leadSecs, ProductUnits, RecentOrders,
     CASE WHEN firstShip IS NULL THEN 3600.0 ELSE toFloat(duration.inSeconds(firstShip, datetime()).seconds) END AS shipSpan,
     CASE WHEN firstOrder IS NULL THEN 3600.0 ELSE toFloat(duration.inSeconds(firstOrder, datetime()).seconds) END AS orderSpan
RETURN shipped AS Shipped, shippedOwn AS ShippedOwn, received AS Received, delivered AS PODelivered,
       round(orderSpan / 3600.0, 1) AS ObservedHours,
       round(shipped / (CASE WHEN shipSpan < 3600.0 THEN 3600.0 ELSE shipSpan END / 3600.0), 2) AS ShippedPerHour,
       round(received / (CASE WHEN orderSpan < 3600.0 THEN 3600.0 ELSE orderSpan END / 3600.0), 2) AS ReceivedPerHour,
       CASE WHEN medianShipSecs IS NULL THEN null ELSE round(medianShipSecs / 60.0, 1) END AS MedianShipMinutes,
       CASE WHEN leadSecs IS NULL THEN null ELSE round(leadSecs / 60.0, 1) END AS POLeadMinutes,
       ProductUnits, RecentOrders;

// :param requesterId => "16";
// :param supplierId => "1";
// :param items => [{productId: "1", qty: 60, recommendedQt: 60}];
// :param stuckOrderIds => ["10248"];
// :param windowDays => 3;
// :param stuckFactor => 3;
// :param orderIdPrefix => "CO-";
// :param justification => "PRIORITY: unblocks customer order 10248 (waiting 3.2 days).";
// :param source => "ui";
// Create a Purchase Order for stuck customer orders (governed). One PO for one Supplier, to free Customer Orders waiting past the stuck threshold. Returns the new PO and the products written; no rows if the checks fail or no line qualifies.
// Same role, justification and source checks as "Create a Purchase Order (governed)", but instead of the restock rule each line's product must be on one of
// $stuckOrderIds, and that order must still be open and still past $stuckFactor times the median time to ship. The justification must start with
// "PRIORITY:" so the approvers see it. A line whose stuck order has shipped meanwhile is left out (the caller reports it).
// v2.3.4: the PO waits in PriorityPoS for Level 3 (not in NewPoS), and gets PRIORITY_FOR to each stuck order its lines qualified through.
MATCH (:RolE {Title:"Procurement Assistant"})-[ar:IS_ACTIVE_ROLE]->(e:Employee {EmployeeID:$requesterId})
WHERE ar.EndDate IS NULL AND trim(coalesce($justification, "")) STARTS WITH "PRIORITY:" AND $source IN ["agent", "ui"]
CALL () {
  MATCH (:OrderStatusFulfilleD)-[f:IS_FULFILLED_ORDER_STATE]->(o:Order)
  WHERE f.FulfillDate >= datetime() - duration({days: $windowDays}) AND o.OrderID STARTS WITH $orderIdPrefix
  RETURN percentileCont(duration.inSeconds(o.OrderDate, f.FulfillDate).seconds, 0.5) AS medianSecs
}
WITH e, medianSecs WHERE medianSecs IS NOT NULL
MATCH (s:Supplier {SupplierID:$supplierId}), (pr:PriorityPoS {Name:"PriorityPoS"})
UNWIND $items AS item
MATCH (s)-[:SUPPLIES]->(p:Product {ProductID:item.productId})<-[:IS_AVAILABLE_PRODUCT]-(:ProductStatusAvailablE)
WHERE item.qty = toInteger(item.qty) AND item.qty > 0
CALL apoc.lock.nodes([p])
WITH e, s, pr, item, p, medianSecs,
     [(:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE]->(o:Order)-[:HAS_ORDER_PRODUCT]->(p)
       WHERE o.OrderID IN $stuckOrderIds AND o.OrderID STARTS WITH $orderIdPrefix
         AND duration.inSeconds(o.OrderDate, datetime()).seconds > $stuckFactor * medianSecs | o] AS stuck
WHERE size(stuck) > 0
WITH e, s, pr, collect({p: p, qty: toInteger(item.qty), rec: item.recommendedQt}) AS lines, collect(stuck) AS stuckLists
WHERE size(lines) > 0
CREATE (pr)-[:IS_PRIORITY_PO_STATE {Date: datetime()}]->(po:PurchaseOrder {PONumber: "PO-" + left(randomUUID(), 5) + right(randomUUID(), 5), PODate: datetime()})
CREATE (po)-[:PO_FOR_SUPPLIER]->(s)
CREATE (po)-[:PO_CREATED_BY {Date: datetime(), Justification: $justification, Source: $source}]->(e)
WITH po, lines, stuckLists
UNWIND stuckLists AS sl
UNWIND sl AS o
WITH DISTINCT po, lines, o
CREATE (po)-[:PRIORITY_FOR {Date: datetime(), Source: $source}]->(o)
WITH po, lines, collect(o.OrderID) AS PriorityFor
UNWIND lines AS l
WITH po, PriorityFor, l, l.p AS p
CREATE (po)-[:HAS_PO_ITEM {POqt: l.qty, RecommendedQt: l.rec, POPriceDiscount: 0.7}]->(p)
RETURN po.PONumber AS PONumber, collect(p.ProductID) AS ProductIDs, round(sum(l.qty * p.UnitPrice * 0.7), 2) AS EstimatedCost, PriorityFor;

// Priority POs -- every PO raised to free stuck Customer Orders: where it stands now, who raised it and who approved it at L3, and whether each order it was raised for has shipped.
MATCH (po:PurchaseOrder)-[:PRIORITY_FOR]->(o:Order)
WITH po, collect({OrderID: o.OrderID, Shipped: EXISTS { (:OrderStatusFulfilleD)-[:IS_FULFILLED_ORDER_STATE]->(o) }}) AS Orders
OPTIONAL MATCH (po)-[cb:PO_CREATED_BY]->(:Employee)-[:HAS_PERSON]->(by:Person)
OPTIONAL MATCH (po)-[ap:HAS_L3_PO_APPROVAL]->(:Employee)-[:HAS_PERSON]->(l3:Person)
OPTIONAL MATCH (po)-[wd:HAS_WAREHOUSE_DELIVERY]->()
RETURN po.PONumber AS PONumber,
       CASE WHEN EXISTS { (:PriorityPoS)-[:IS_PRIORITY_PO_STATE]->(po) } THEN "waiting for L3"
            WHEN EXISTS { (:ApprovedPoS)-[:IS_APPROVED_PO_STATE]->(po) } THEN "approved"
            WHEN EXISTS { (:ClosedPoS)-[:IS_CLOSED_PO_STATE]->(po) } THEN "closed"
            WHEN wd IS NOT NULL THEN "delivered"
            WHEN EXISTS { (:SubmittedPoS)-[:IS_SUBMITTED_PO_STATE]->(po) } THEN "with the supplier"
            ELSE "other" END AS State,
       by.FirstName + " " + by.LastName AS RaisedBy, cb.Source AS Source, toString(cb.Date) AS Raised,
       l3.FirstName + " " + l3.LastName AS ApprovedByL3, toString(ap.Date) AS Approved,
       CASE WHEN wd IS NULL THEN null ELSE round(duration.inSeconds(cb.Date, wd.Date).seconds / 3600.0, 1) END AS HoursToDelivery,
       Orders, size([x IN Orders WHERE x.Shipped]) AS OrdersShipped
ORDER BY Raised DESC;


//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// Query Examples to Run Against the NorthWind Graph Data Model 
// These are examples of queries that can be used to extract insights from the NorthWind Graph Data Model.
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Total Amount of OrderID 10461
MATCH (o:Order {OrderID:"10461"})-[r:HAS_ORDER_PRODUCT]->(p:Product)
RETURN o.OrderID, SUM(r.Quantity * r.UnitPrice) AS TotalAmmountOrder;

// Total Amount of OrderID 10461 broken down by Product
MATCH (o:Order {OrderID:"10461"})-[r:HAS_ORDER_PRODUCT]->(p:Product)
RETURN o.OrderID, p.ProductName, r.Quantity , r.UnitPrice, r.Quantity * r.UnitPrice AS AmmountByProduct
ORDER BY AmmountByProduct DESC;

// Top 25 Orders by Total Amount
MATCH (o:Order)-[r:HAS_ORDER_PRODUCT]->(p:Product)
RETURN o.OrderID, SUM(r.Quantity * r.UnitPrice) AS TotalAmmountOrder 
ORDER BY TotalAmmountOrder DESC
LIMIT 25;

// Top 10 Customers by Number of Orders
MATCH (c:Customer)<-[:HAS_ORDER_CUSTOMER]-(o:Order)
RETURN c.CustomerID, COUNT(o) AS NumberOfOrders
ORDER BY NumberOfOrders DESC
LIMIT 10;

// Top 10 Employees by Number of Orders Sold
MATCH (p:Person)<-[]-(e:Employee)<-[:SOLD_BY]-(o:Order)
RETURN e.EmployeeID, p.FirstName, p.LastName, COUNT(o) AS NumberOfOrdersSold
ORDER BY NumberOfOrdersSold DESC
LIMIT 10;

// Employees by Average Discount Given
MATCH (n)<-[:HAS_PERSON]-(e:Employee)<-[:SOLD_BY]-(o:Order)-[details:HAS_ORDER_PRODUCT]->(:Product)
RETURN n.FirstName, n.LastName,e.EmployeeID AS EmployeeID, 
       round(avg(details.Discount), 4) AS AverageDiscount, 
       count(details) AS LinesSold
ORDER BY AverageDiscount DESC;

// Total Sales by Region
MATCH (r:Regions)-[:HAS_TERRITORY]->(t:Territory)-[:HAS_EMPLOYEE]->(e:Employee)<-[:SOLD_BY]-(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)
RETURN r.RegionID, r.RegionDescription, SUM( (details.Quantity * details.UnitPrice) ) AS TotalSales
ORDER BY TotalSales DESC;

// Total Sales by Region and Territory
MATCH (r:Regions)-[:HAS_TERRITORY]->(t:Territory)-[:HAS_EMPLOYEE]->(e:Employee)<-[:SOLD_BY]-(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)
RETURN r.RegionID, r.RegionDescription, t.TerritoryDescription, SUM( (details.Quantity * details.UnitPrice) ) AS TotalSales
ORDER BY TotalSales DESC;

// Total Sales by Category
MATCH (cat:ProductCategorY)-[:IS_PRODUCT_CATEGORY_OF]->(p:Product)<- [details:HAS_ORDER_PRODUCT]-(o:Order)
RETURN cat.CategoryName, SUM( (details.Quantity * details.UnitPrice) ) AS TotalSales
ORDER BY TotalSales DESC;

// Total Sales by Employee
MATCH (s:Person)<-[]-(e:Employee)<-[:SOLD_BY]-(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)
RETURN e.EmployeeID, s.FirstName, s.LastName, SUM( (details.Quantity * details.UnitPrice) ) AS TotalSales
ORDER BY TotalSales DESC;

// Total Product Orders, Stock Available, and Supply Orders 
MATCH (u)<-[:HAS_SUPPLY_ORDER]-(p:Product)-[:HAS_INVENTORY_LEVEL]->(s:InventoryLevel), (o:Order)-[details:HAS_ORDER_PRODUCT]->(p)
RETURN p.ProductID, p.ProductName, SUM(details.Quantity) AS TotalOrdered, s.UnitsInStock AS StockAvailable, u.UnitsOnOrder AS SupplyOrders
ORDER BY TotalOrdered DESC;

// Top 5 Products by Number of Orders
MATCH (c:Customer)<-[:HAS_ORDER_CUSTOMER]-(o:Order)-[:HAS_ORDER_PRODUCT]->(p:Product)
RETURN c.CompanyName, p.ProductName, count(o) AS orders
ORDER BY orders DESC
LIMIT 5;

// Products Never Ordered by a Customer
MATCH (p:Product)
WHERE NOT (p)<-[:HAS_ORDER_PRODUCT]-(:Order)
RETURN p.ProductName;

// Products Currently Below Restock Threshold, with their Supplier
MATCH (p:Product)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel), (p)-[:HAS_REORDER_LEVEL]->(r:ReorderLevel), (p)-[:HAS_PRODUCT_SUPPLIER]->(s:Supplier)
WHERE i.UnitsInStock <= r.StockThreshold
RETURN p.ProductName, i.UnitsInStock, r.StockThreshold, s.CompanyName AS Supplier
ORDER BY i.UnitsInStock ASC;

// At-Risk Products -- below Restock Threshold with NO Purchase Order currently in flight to resupply them
MATCH (p:Product)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel), (p)-[:HAS_REORDER_LEVEL]->(r:ReorderLevel)
WHERE i.UnitsInStock <= r.StockThreshold
OPTIONAL MATCH (po:PurchaseOrder)-[:HAS_PO_ITEM]->(p)
WHERE (po)<-[:IS_NEW_PO_STATE]-(:NewPoS) OR (po)<-[:IS_PRIORITY_PO_STATE]-(:PriorityPoS) OR (po)<-[:IS_APPROVED_PO_STATE]-(:ApprovedPoS) OR (po)<-[:IS_SUBMITTED_PO_STATE]-(:SubmittedPoS)
WITH p, i, r, count(po) AS InFlightPOs
WHERE InFlightPOs = 0
RETURN p.ProductName, i.UnitsInStock, r.StockThreshold
ORDER BY i.UnitsInStock ASC;

// Supplier Reliability -- RFQ Rejection Rate
MATCH (s:Supplier)<-[:RFQ_FROM_SUPPLIER]-(rfq:RFQ)
WITH s, count(rfq) AS TotalRFQs,
     count(CASE WHEN (rfq)<-[:IS_SUPPLIER_REJECTED_RFQ_STATE]-() THEN 1 END) AS RejectedRFQs
WHERE TotalRFQs > 0
RETURN s.CompanyName, TotalRFQs, RejectedRFQs, round(100.0 * RejectedRFQs / TotalRFQs, 1) AS RejectionRatePct
ORDER BY RejectionRatePct DESC;

// PO Rejection Value by Approval Level -- where is procurement friction concentrated?
MATCH (po:PurchaseOrder)-[r:HAS_L1_PO_REJECTION|HAS_L2_PO_REJECTION|HAS_L3_PO_REJECTION]->(:Employee), (po)-[poi:HAS_PO_ITEM]->(p:Product)
WITH type(r) AS RejectionLevel, po, SUM(poi.POqt * (p.UnitPrice * poi.POPriceDiscount)) AS POCost
RETURN RejectionLevel, count(DISTINCT po) AS RejectedPOs, round(SUM(POCost), 2) AS TotalRejectedValue
ORDER BY TotalRejectedValue DESC;

// Approval Workload by Employee -- who is doing the most PO/RFQ vetting?
MATCH (p)<-[:HAS_PERSON]-(e:Employee)<-[r:HAS_L1_PO_APPROVAL|HAS_L2_PO_APPROVAL|HAS_L3_PO_APPROVAL|HAS_L1_PO_REJECTION|HAS_L2_PO_REJECTION|HAS_L3_PO_REJECTION|HAS_BUYER_RFQ_APPROVAL|HAS_BUYER_RFQ_REJECTION]-()
RETURN e.EmployeeID, p.FirstName, count(r) AS ActionsTaken
ORDER BY ActionsTaken DESC;

// Open Customer Orders currently blocked, waiting on Product Inventory to fulfill
MATCH (:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE]->(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel), (o)-[:HAS_ORDER_CUSTOMER]->(c:Customer)
WITH c, o, collect({ProductName: p.ProductName, Ordered: details.Quantity, InStock: inv.UnitsInStock, Shortfall: details.Quantity - inv.UnitsInStock}) AS lines
WITH c, o, [line IN lines WHERE line.Shortfall > 0] AS blockingProducts
WHERE size(blockingProducts) > 0
RETURN c.CompanyName AS Customer, o.OrderID, o.OrderDate, duration_between(DateTime(),o.OrderDate) AS TimeWaiting ,blockingProducts
ORDER BY o.OrderDate ASC;

// Top Products by Total Quantity Ordered to Date, and the Customer that ordered the most of that Product
MATCH (:OrderStatusFulfilleD)-[]->(o)-[r1:HAS_ORDER_PRODUCT]->(p), (o)-[:HAS_ORDER_CUSTOMER]-(c)
WITH p, c, sum(r1.Quantity) AS qty
WITH p, max(qty) AS maxQty
MATCH (:OrderStatusFulfilleD)-[]->(o2)-[r2:HAS_ORDER_PRODUCT]->(p), (o2)-[:HAS_ORDER_CUSTOMER]-(c2)
WITH p, maxQty, c2, sum(r2.Quantity) AS qty2
WHERE qty2 = maxQty
RETURN p.ProductName AS Product, maxQty AS QuantityOrderedToDate, c2.CompanyName AS CustomerName
ORDER BY QuantityOrderedToDate DESC;

// Top 10 Customers that ordered the most of each Product
MATCH (:OrderStatusFulfilleD)-[]->(o)-[r1:HAS_ORDER_PRODUCT]->(p), (o)-[:HAS_ORDER_CUSTOMER]-(c)
WITH p, c, sum(r1.Quantity) AS qty
ORDER BY p.ProductName, qty DESC
WITH p, collect({CustomerName: c.CompanyName, QuantityOrderedToDate: qty}) AS buyers
UNWIND buyers[0..10] AS buyer
RETURN p.ProductName AS Product, buyer.QuantityOrderedToDate AS QuantityOrderedToDate, buyer.CustomerName AS CustomerName
ORDER BY Product, QuantityOrderedToDate DESC;

// Open Customer Orders waiting time (short query to see how long Orders have been waiting to be fulfilled)
MATCH (:OrderStatusOpeN)-[]->(o:Order)-[]->(c:Customer) 
RETURN o.OrderID,c.CompanyName AS Customer , o.OrderDate AS OrderDate, duration_between(DateTime(),o.OrderDate) AS TimeWaiting;

// Fulfilled Customer Orders - Time to Fulfill 
MATCH (:OrderStatusFulfilleD)-[f]->(o:Order)-[]->(c:Customer) 
RETURN o.OrderID,c.CompanyName AS Customer , o.OrderDate AS OrderDate, duration_between(f.FulfillDate,o.OrderDate) AS TimeToFulfill ORDER BY TimeToFulfill DESC;

// Available Products Urgently Needed to Fulfill Blocked Customer Orders (Might influence vetting proecess of new Purchase Orders and/or RFQ's)
MATCH (:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE]->(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel), (p)<-[:IS_AVAILABLE_PRODUCT]-(a:ProductStatusAvailablE)
WHERE details.Quantity > inv.UnitsInStock
WITH p, inv, count(DISTINCT o) AS BlockedOrders, sum(details.Quantity - inv.UnitsInStock) AS TotalUnitsShort
OPTIONAL MATCH (po:PurchaseOrder)-[:HAS_PO_ITEM]->(p)
WHERE (po)<-[:IS_NEW_PO_STATE]-(:NewPoS) OR (po)<-[:IS_PRIORITY_PO_STATE]-(:PriorityPoS) OR (po)<-[:IS_APPROVED_PO_STATE]-(:ApprovedPoS) OR (po)<-[:IS_SUBMITTED_PO_STATE]-(:SubmittedPoS)
WITH p, inv, BlockedOrders, TotalUnitsShort, count(po) AS POsAlreadyInFlight
RETURN p.ProductName, inv.UnitsInStock, BlockedOrders, TotalUnitsShort, POsAlreadyInFlight
ORDER BY TotalUnitsShort DESC;

// Full Resubmission Lineage -- how many times has a Purchase Order's line item journey been rejected and resubmitted?
// This is the kind of query that needs a recursive CTE (or isn't supported at all) in most relational databases --
// here it's a one-line variable-length path traversal.
MATCH chain = (latest:PurchaseOrder)-[:HAS_PREVIOUS_PO*1..]->(original:PurchaseOrder)
WHERE NOT ()-[:HAS_PREVIOUS_PO]->(latest)
RETURN latest.PONumber AS CurrentPO, original.PONumber AS OriginalPO, length(chain) AS TimesRejectedAndResubmitted
ORDER BY TimesRejectedAndResubmitted DESC;

// Full Context Trace for a single Purchase Order -- everything within 2 hops (edit PONumber).
// Run this one on the Graph console: it visually shows every Employee, Supplier, RFQ, Product, and
// state Collection touching one PO, without a single JOIN or ETL step -- the graph IS the answer.
MATCH path = (po:PurchaseOrder {PONumber:"PO-XXXXXXX"})-[*1..2]-(connected)
RETURN path;

// :param closedPOs => 10;
// PO and RFQ decision trace -- every decision on the most recently closed purchase orders and on their RFQs: who decided what, when, through which channel (simulation, agent or ui), and why; one PO after another, oldest decision first.
// An audit history of each closed PO's life: raised, approved or rejected at each level, resubmitted, the RFQ approved or rejected,
// delivered and paid. It reads every relationship from the PO and from its RFQs to the Employee who acted. Change $closedPOs for more or fewer POs.
MATCH (p:PurchaseOrder)<-[c:IS_CLOSED_PO_STATE]-(:ClosedPoS)
WITH p, c.Date AS Closed
ORDER BY Closed DESC
LIMIT $closedPOs
CALL (p) {
  MATCH (p)-[d]->(e:Employee)
  RETURN "PO" AS Object, p.PONumber AS ObjectNumber, type(d) AS Decision, d AS rel, e
  UNION ALL
  MATCH (p)<-[:IS_RFQ_FOR_PO]-(r:RFQ)-[d]->(e:Employee)
  RETURN "RFQ" AS Object, r.RFQNumber AS ObjectNumber, type(d) AS Decision, d AS rel, e
}
RETURN p.PONumber AS PO, Closed, Object, ObjectNumber, Decision,
       rel.Date AS Date,
       rel.Source AS Source,
       coalesce(rel.Comment, rel.Justification) AS Reason,
       e.EmployeeID AS By,
       [(e)-[:HAS_PERSON]->(pe:Person) | pe.FirstName + " " + pe.LastName][0] AS Name
ORDER BY Closed DESC, PO, Date;

// Product Recommendation for Customers Based on the Most-Ordered Products by Other Customers (if you ran the Recommendation Engine commands earlier )
MATCH (c:Customer)<-[:HAS_ORDER_CUSTOMER]-(o:Order)-[:HAS_ORDER_PRODUCT]->(p:Product)
<-[:HAS_ORDER_PRODUCT]-(o2:Order)-[:HAS_ORDER_PRODUCT]->(p2:Product)<-[:IS_PRODUCT_CATEGORY_OF]-(:ProductCategorY)-[:IS_PRODUCT_CATEGORY_OF]->(p)
WHERE c.CustomerID = 'ANTON' and NOT( (c)<-[:HAS_ORDER_CUSTOMER]-(:Order)-[:HAS_ORDER_PRODUCT]->(p2) )
RETURN c.CompanyName, p.ProductName AS has_purchased, p2.ProductName AS has_also_purchased, count(DISTINCT o2) AS occurrences
ORDER BY occurrences DESC
LIMIT 5;

// The Inventory Level Report 
// To visualize the Product's Inventory Levels, Supply Orders (RFQ Approved) pending fulfillment, Stock Threshold, Open Customer Orders, 
// and Open PO's to resupply from Today on the Graph console, use the following query:
  // Product Supply/Demand Dashboard -- one row per Product, ordered by name
  MATCH ()-[:IS_AVAILABLE_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel),
        (p)-[:HAS_REORDER_LEVEL]->(r:ReorderLevel),
        (p)-[:HAS_SUPPLY_ORDER]->(suo:OrderLevel)
  // Open Customer Order demand for this Product
  OPTIONAL MATCH (:OrderStatusOpeN)-[:IS_OPEN_ORDER_STATE]->(o:Order)-[details:HAS_ORDER_PRODUCT]->(p)
  WITH p, inv, r, suo,
       count(DISTINCT o) AS OpenCustomerOrders,
       coalesce(sum(details.Quantity), 0) AS QtyDemanded
  // Quantity confirmed by an approved RFQ, not yet delivered by the Warehouse
  OPTIONAL MATCH (po:PurchaseOrder)-[:HAS_APPROVED_RFQ]->(:RFQ)-[rfi:HAS_RFQ_ITEM]->(p)
  WHERE NOT (po)-[:HAS_WAREHOUSE_DELIVERY]->()
  WITH p, inv, r, suo, OpenCustomerOrders, QtyDemanded,
       coalesce(sum(rfi.RFQqt), 0) AS QtyApprovedRFQPendingDelivery
  // Quantity requested via an open PO that does NOT yet have an approved RFQ
  // (excluded here to avoid double-counting the same units already captured above)
  OPTIONAL MATCH (po2:PurchaseOrder)-[poi2:HAS_PO_ITEM]->(p)
  WHERE ((po2)<-[:IS_NEW_PO_STATE]-(:NewPoS)
      OR (po2)<-[:IS_PRIORITY_PO_STATE]-(:PriorityPoS)
      OR (po2)<-[:IS_APPROVED_PO_STATE]-(:ApprovedPoS)
      OR (po2)<-[:IS_SUBMITTED_PO_STATE]-(:SubmittedPoS))
    AND NOT (po2)-[:HAS_APPROVED_RFQ]->(:RFQ)
  WITH p, inv, r, suo, OpenCustomerOrders, QtyDemanded, QtyApprovedRFQPendingDelivery,
       coalesce(sum(poi2.POqt), 0) AS QtyOpenPOsNotYetConfirmed
  RETURN p.ProductName AS ProductName,
         inv.UnitsInStock AS UnitsInStock,
         r.StockThreshold AS StockThreshold,
         suo.UnitsOnOrder AS UnitsOnOrder_Tracked,
         QtyApprovedRFQPendingDelivery AS QtyApprovedRFQPendingDelivery,
         QtyOpenPOsNotYetConfirmed AS QtyOpenPOsNotYetConfirmed,
         (QtyApprovedRFQPendingDelivery + QtyOpenPOsNotYetConfirmed) AS TotalIncomingQty,
         OpenCustomerOrders AS OpenCustomerOrders,
         QtyDemanded AS QtyDemanded
  ORDER BY ProductName;

// Check for Open Orders that can be fulfilled (all lines have sufficient stock) and return the first 100 of them, ordered by OrderID and OrderDate. 
// This is part of the Order Fulfillment process, where the Warehouse Clerk will fulfill Open Customer Orders that have sufficient stock 
// for every Product line, ship them, and update the Inventory Levels accordingly.
// v2.3.2 fix: the counts are now grouped by Order only (grouping by Order line made count(details) always 1), and LIMIT 100 counts Orders, not lines.
MATCH (op:OrderStatusOpeN {Status:"Open"})-[:IS_OPEN_ORDER_STATE]->(o:Order)-[details:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel)
WITH o, count(details) AS TotalLines, sum(CASE WHEN inv.UnitsInStock >= details.Quantity THEN 1 ELSE 0 END) AS LinesWithStock
WHERE TotalLines = LinesWithStock
WITH o ORDER BY o.OrderID, o.OrderDate LIMIT 100
MATCH (o)-[details:HAS_ORDER_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(inv:InventoryLevel)
RETURN o.OrderID, o.OrderDate, p.ProductName, inv.UnitsInStock, details.Quantity
ORDER BY o.OrderID;

// PO Creation - TEST QUERY — no writes, inspect the reorder logic per product
// This is the logic that the PO Creation process uses to determine if a Product needs to be reordered and how much to order.
MATCH (s:Supplier)-[:SUPPLIES]->(p:Product)<-[:IS_AVAILABLE_PRODUCT]-(a:ProductStatusAvailablE),
  (r:ReorderLevel)<-[:HAS_REORDER_LEVEL]-(p)-[:HAS_INVENTORY_LEVEL]->(i:InventoryLevel)
OPTIONAL MATCH (activePO:PurchaseOrder)-[poi2:HAS_PO_ITEM]->(p)
WHERE (activePO)<-[:IS_NEW_PO_STATE]-(:NewPoS)
   OR (activePO)<-[:IS_PRIORITY_PO_STATE]-(:PriorityPoS)
   OR (activePO)<-[:IS_APPROVED_PO_STATE]-(:ApprovedPoS)
   OR (activePO)<-[:IS_SUBMITTED_PO_STATE]-(:SubmittedPoS)
WITH s, p, r, i, SUM(coalesce(poi2.POqt, 0)) AS AlreadyPendingQty
OPTIONAL MATCH (p)<-[op:HAS_ORDER_PRODUCT]-(:Order)<-[:IS_OPEN_ORDER_STATE]-()
WITH s, p, r, i, AlreadyPendingQty, SUM(coalesce(op.Quantity, 0)) AS OpenOrderQty
WITH s, p, r, i, AlreadyPendingQty, OpenOrderQty,
     i.UnitsInStock + AlreadyPendingQty - OpenOrderQty AS EffectiveAvailable
RETURN
  p.ProductID AS ProductID,
  p.ProductName AS ProductName,
  s.SupplierID AS SupplierID,
  i.UnitsInStock AS UnitsInStock,
  AlreadyPendingQty,
  OpenOrderQty,
  EffectiveAvailable,
  r.StockThreshold AS StockThreshold,
  (EffectiveAvailable - (r.StockThreshold * 0.5) <= r.StockThreshold) AS WouldTriggerReorder,
  (r.StockThreshold - EffectiveAvailable + (r.StockThreshold * 2)) AS WouldOrderQty
ORDER BY WouldTriggerReorder DESC, ProductID;

//** Inventory concurrency test **
// Run the Python script that fulfills Open Customer Orders (python NorthwindPlus_Stress_Test.py --loop order-fulfillment --rate 4 &) in multiple windows to see how the system handles concurrent fulfillment of the same Order.
// As it runs, run the following query to see if the stock levels are being updated correctly and no one goes below zero.

//Products with Low (<10) Inventory 
MATCH ()-[:IS_AVAILABLE_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(i) WHERE i.UnitsInStock < 10 RETURN p.ProductName, i.UnitsInStock;

// If too many products are below 10 units in stock, you can run the following query to restock them (for demonstration purposes only).
// Cheat the system  - Increment the stock of all products by 50 units to simulate a restock event (for demonstration purposes).
MATCH ()-[:IS_AVAILABLE_PRODUCT]->(p:Product)-[:HAS_INVENTORY_LEVEL]->(i) SET i.UnitsInStock = i.UnitsInStock+50;


// Visualize the schema
  CALL db.schema.visualization();

//**PO Vetting concurency test**
// Try running multiple instances of the PO Vetting process (the Python script) at the same time to see how the system handles concurrent vetting of the same PO.

// Before you begin, run this query to see how many PO's are on each state:
MATCH p=(n:PoS)-[]->()-[]->() RETURN p;

// Run the Vetting process (python NorthwindPlus_Stress_Test.py --loop po-vetting --rate 4 &) in multiple windows 
// While it runs, run the following query to see the PO's and their Approve/Rejection state -  
// there should not be any PO's that are in the same or conflicting state (Approved or Rejected) at the same time.   

// PO Vetting status by PONumber and Vetting Date
MATCH (po:PurchaseOrder)-[r]->(e:Employee)<-[:IS_ACTIVE_ROLE]-(role)
WHERE type(r) IN [
  'HAS_L1_PO_REJECTION','HAS_L2_PO_REJECTION','HAS_L3_PO_REJECTION',
  'HAS_L1_PO_APPROVAL','HAS_L2_PO_APPROVAL','HAS_L3_PO_APPROVAL'
]
RETURN po.PONumber AS PONumber,
       CASE WHEN type(r) ENDS WITH 'REJECTION' THEN 'Rejected on' ELSE 'Approved on' END AS State,
       r.Date AS VettingDate,
       ' by ' AS Who,
       e.Email AS Employee,
       role.Title
ORDER BY PONumber, VettingDate ASC;

// Total Units Ordered from Suppliers, Total Amount Paid to Suppliers, Total Units Sold, Total Revenue, and Gross Profit
CALL {
  MATCH (po:PurchaseOrder)-[i:HAS_PO_ITEM]-(p)
  RETURN sum(i.POqt) AS UnitsOrderedFromSuppliers,
         sum(i.POqt * i.POPriceDiscount * p.UnitPrice) AS AmountPaidToSuppliers
}
CALL {
  MATCH (o:Order)-[i:HAS_ORDER_PRODUCT]-(p)
  RETURN sum(i.Quantity) AS UnitsSold,
         sum(i.Quantity * p.UnitPrice) AS Revenue
}
RETURN UnitsSold, Revenue, UnitsOrderedFromSuppliers, AmountPaidToSuppliers,
       Revenue - AmountPaidToSuppliers AS GrossProfit;

// Total Units Ordered from Suppliers (fulfilled), Total Amount Paid to Suppliers, Total Units Sold (fulfilled), Total Revenue, and Gross Profit
CALL {
  MATCH ()-[:IS_CLOSED_PO_STATE]->(po:PurchaseOrder)-[:HAS_APPROVED_RFQ]-()-[i:HAS_RFQ_ITEM]-(p)
  RETURN sum(i.RFQqt) AS UnitsOrderedFromSuppliers,
         sum(i.RFQqt * i.RFQcost) AS AmountPaidToSuppliers
}
CALL {
  MATCH ()-[:IS_FULFILLED_ORDER_STATE]->(o:Order)-[i:HAS_ORDER_PRODUCT]-(p)
  RETURN sum(i.Quantity) AS UnitsSold,
         sum(i.Quantity * (i.UnitPrice - (i.Discount * i.UnitPrice))) AS Revenue
}
RETURN UnitsSold, Revenue, UnitsOrderedFromSuppliers, AmountPaidToSuppliers,
       Revenue - AmountPaidToSuppliers AS GrossProfit;


// Total Units Ordered from Suppliers (fulfilled), Total Amount Paid to Suppliers, Total Units Sold (fulfilled), Total Revenue, and Gross Profit for the last 1 hour 
// (to be run during the simulation)
WITH datetime() - duration('PT1H') AS since  // Past hour
CALL (since) {
  MATCH ()-[r1:IS_CLOSED_PO_STATE]->(po:PurchaseOrder)-[:HAS_APPROVED_RFQ]-()-[i:HAS_RFQ_ITEM]-(p)
  WHERE r1.Date >= since
  RETURN sum(i.RFQqt) AS UnitsOrderedFromSuppliers,
         sum(i.RFQqt * i.RFQcost) AS AmountPaidToSuppliers
}
CALL (since) {
  MATCH ()-[r2:IS_FULFILLED_ORDER_STATE]->(o:Order)-[i:HAS_ORDER_PRODUCT]-(p)
  WHERE r2.FulfillDate >= since     // v2.3.2 fix: IS_FULFILLED_ORDER_STATE carries FulfillDate, not Date
  RETURN sum(i.Quantity) AS UnitsSold,
         sum(i.Quantity * (i.UnitPrice - (i.Discount * i.UnitPrice))) AS Revenue
}
RETURN UnitsSold, Revenue, UnitsOrderedFromSuppliers, AmountPaidToSuppliers,
       Revenue - AmountPaidToSuppliers AS GrossProfit;       

// Outgoing vs. Incoming edges for all nodes in the graph, ordered by IncomingCount descending. 
// This is a good way to see which nodes are the most connected and which nodes are the most important in the graph. Supernodes
MATCH (n)
OPTIONAL MATCH (n)-[r_out]->()
OPTIONAL MATCH (n)<-[r_in]-()
RETURN n AS Node,
       properties(n),
       count(DISTINCT r_out) AS OutgoingCount,
       count(DISTINCT r_in) AS IncomingCount
ORDER BY IncomingCount DESC;

// Nodes to Edges ratio
MATCH (n)
WITH count(n) AS totalNodes
MATCH ()-[r]->()
WITH totalNodes, count(r) AS totalEdges
RETURN 
  totalNodes, 
  totalEdges, 
  CASE 
    WHEN totalEdges = 0 THEN null 
    ELSE "1:" + toString(totalEdges / toFloat(totalNodes))
  END AS NodesToEdgesRatio;


//--------------------------------------------------------------------------------------------------------------------------------------------------------------//
// ** Inconsistencies and Data Quality Checks after the simulation **
//--------------------------------------------------------------------------------------------------------------------------------------------------------------//

// Find duplicate relationships between nodes (same type of relationship between the same two nodes - should not happen)
// This is a good way to find inconsistencies in the graph data model after the simulation of the NorthWind Application Graph Data Model.
MATCH (a)-[r]->(b)
WITH a, b, type(r) AS relType, count(r) AS cnt, collect(r) AS rels
WHERE cnt > 1
RETURN a, b, relType, cnt, rels
ORDER BY cnt DESC;

// Find Purchase Orders that have more than one active state (should not happen) - alternative query
UNWIND ["IS_NEW_PO_STATE","IS_PRIORITY_PO_STATE","IS_APPROVED_PO_STATE","IS_SUBMITTED_PO_STATE","IS_REJECTED_PO_STATE",
        "IS_CLOSED_PO_STATE","IS_SUPPLIER_OPEN_PO_STATE","IS_SUPPLIER_NEW_PO_STATE",
        "HAS_WAREHOUSE_DELIVERY","HAS_FINANCE_PAYMENT","IS_OPEN_ORDER_STATE",
        "IS_FULFILLED_ORDER_STATE","HAS_SHIPMENT_INFO","IS_SUPPLIER_NEW_RFQ",
        "IS_SUPPLIER_REJECTED_RFQ_STATE"] AS relType
CALL (relType) {
    MATCH (a)-[r]->(b) WHERE type(r) = relType
    WITH a, b, count(r) AS cnt
    WHERE cnt > 1
    RETURN a, b, cnt
}
RETURN a, b, relType, cnt
ORDER BY cnt DESC;

// Find Purchase Orders that have more than one active state (should not happen) - alternative query
MATCH (a)-[r:IS_NEW_PO_STATE]->(b) WITH a, b, "IS_NEW_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_PRIORITY_PO_STATE]->(b) WITH a, b, "IS_PRIORITY_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_APPROVED_PO_STATE]->(b) WITH a, b, "IS_APPROVED_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_SUBMITTED_PO_STATE]->(b) WITH a, b, "IS_SUBMITTED_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_REJECTED_PO_STATE]->(b) WITH a, b, "IS_REJECTED_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_CLOSED_PO_STATE]->(b) WITH a, b, "IS_CLOSED_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_SUPPLIER_OPEN_PO_STATE]->(b) WITH a, b, "IS_SUPPLIER_OPEN_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_SUPPLIER_NEW_PO_STATE]->(b) WITH a, b, "IS_SUPPLIER_NEW_PO_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:HAS_WAREHOUSE_DELIVERY]->(b) WITH a, b, "HAS_WAREHOUSE_DELIVERY" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:HAS_FINANCE_PAYMENT]->(b) WITH a, b, "HAS_FINANCE_PAYMENT" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_OPEN_ORDER_STATE]->(b) WITH a, b, "IS_OPEN_ORDER_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_FULFILLED_ORDER_STATE]->(b) WITH a, b, "IS_FULFILLED_ORDER_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:HAS_SHIPMENT_INFO]->(b) WITH a, b, "HAS_SHIPMENT_INFO" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_SUPPLIER_NEW_RFQ]->(b) WITH a, b, "IS_SUPPLIER_NEW_RFQ" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
UNION ALL
MATCH (a)-[r:IS_SUPPLIER_REJECTED_RFQ_STATE]->(b) WITH a, b, "IS_SUPPLIER_REJECTED_RFQ_STATE" AS relType, count(r) AS cnt WHERE cnt > 1 RETURN a, b, relType, cnt
ORDER BY cnt DESC;

// Find Purchase Orders that have been approved and rejected at the same time by the same Employee (should not happen)
MATCH pathl1 = (e)<-[:HAS_L1_PO_APPROVAL]-(po:PurchaseOrder)-[:HAS_L1_PO_REJECTION]->(e2)
RETURN "L1" AS Level, po.PONumber AS PONumber, pathl1 AS InconsistentPath
UNION ALL
MATCH pathl2 = (e)<-[:HAS_L2_PO_APPROVAL]-(po:PurchaseOrder)-[:HAS_L2_PO_REJECTION]->(e2)
RETURN "L2" AS Level, po.PONumber AS PONumber, pathl2 AS InconsistentPath
UNION ALL
MATCH pathl3 = (e)<-[:HAS_L3_PO_APPROVAL]-(po:PurchaseOrder)-[:HAS_L3_PO_REJECTION]->(e2)
RETURN "L3" AS Level, po.PONumber AS PONumber, pathl3 AS InconsistentPath;

// Find Purchase Orders that have more than one active state (should not happen)
MATCH (po:PurchaseOrder)
WITH po,
     count{ (po)<-[:IS_NEW_PO_STATE]-() }       AS isNew,
     count{ (po)<-[:IS_PRIORITY_PO_STATE]-() }  AS isPriority,
     count{ (po)<-[:IS_APPROVED_PO_STATE]-() }  AS isApproved,
     count{ (po)<-[:IS_SUBMITTED_PO_STATE]-() } AS isSubmitted,
     count{ (po)<-[:IS_REJECTED_PO_STATE]-() }  AS isRejected,
     count{ (po)<-[:IS_CLOSED_PO_STATE]-() }    AS isClosed,
     count{ (po)<-[:IS_CANCELLED_PO_STATE]-() } AS isCancelled
WITH po, isNew, isPriority, isApproved, isSubmitted, isRejected, isClosed, isCancelled,
     (CASE WHEN isNew>0 THEN 1 ELSE 0 END + CASE WHEN isPriority>0 THEN 1 ELSE 0 END + CASE WHEN isApproved>0 THEN 1 ELSE 0 END
    + CASE WHEN isSubmitted>0 THEN 1 ELSE 0 END + CASE WHEN isRejected>0 THEN 1 ELSE 0 END
    + CASE WHEN isClosed>0 THEN 1 ELSE 0 END + CASE WHEN isCancelled>0 THEN 1 ELSE 0 END) AS activeStates
WHERE activeStates <> 1
RETURN po.PONumber AS PONumber, isNew, isPriority, isApproved, isSubmitted, isRejected, isClosed, isCancelled, activeStates
ORDER BY activeStates DESC;

// Find Inventory Levels that are below zero (should not happen)
MATCH (i:InventoryLevel) WHERE i.UnitsInStock < 0
RETURN i.UnitsInStock AS UnitsInStock, i;

// Find Supply Orders that are below zero (should not happen)
MATCH (p:Product)-[:HAS_SUPPLY_ORDER]-(suo)
WHERE suo.UnitsOnOrder < 0
RETURN p.ProductID AS ProductID, suo.UnitsOnOrder AS UnitsOnOrder;

// Find Open Orders that have been fulfilled (should not happen)
MATCH (o:Order)
WITH o,
     count{ (o)<-[:IS_OPEN_ORDER_STATE]-() }      AS isOpen,
     count{ (o)<-[:IS_FULFILLED_ORDER_STATE]-() } AS isFulfilled
WHERE (isOpen > 0 AND isFulfilled > 0) OR isFulfilled > 1
RETURN o.OrderID AS OrderID, isOpen, isFulfilled;

// Find Purchase Orders that have been paid but not yet delivered (should not happen)
MATCH (po:PurchaseOrder)-[:HAS_FINANCE_PAYMENT]->()
WHERE NOT (po)-[:HAS_WAREHOUSE_DELIVERY]->()
RETURN po.PONumber AS PONumber;




// v2.3.3: The approval bands must be contiguous and increasing -- each level's ApprovalBase must equal the previous level's ApprovalLimit.
// A gap leaves every PO whose cost falls inside it stuck in NewPoS forever (see **Approval Policy Change**). The 0.001 allows for floating-point rounding.
MATCH (l1:RolE {Title:"Level1Approver"}), (l2:RolE {Title:"Level2Approver"}), (l3:RolE {Title:"Level3Approver"})
RETURN l1.ApprovalLimit AS L1Limit, l2.ApprovalBase AS L2Base, l2.ApprovalLimit AS L2Limit, l3.ApprovalBase AS L3Base, l3.ApprovalLimit AS L3Limit,
       (abs(l2.ApprovalBase - l1.ApprovalLimit) < 0.001 AND abs(l3.ApprovalBase - l2.ApprovalLimit) < 0.001
        AND l1.ApprovalLimit < l2.ApprovalLimit AND l2.ApprovalLimit < l3.ApprovalLimit) AS BandsAreContiguous;


//  End of Query Examples  //

// I invite you to explore the NorthWind Graph Data Model and create your own queries to extract insights and stress test the model (and the Graph Database).


