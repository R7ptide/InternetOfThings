= Contextualization <sec:context>
== The smart factory and the digital twin
A smart factory instruments its machines and processes so that their state can be measured, communicated and acted on automatically. Typical IoT systems are described in layers: a perception layer with sensors and actuators, a communication layer that moves the data, a processing layer that stores and analyses it, and an application layer that presents it to users @atzori2010internet. Our system follows this model, as @sec:arch shows.

A digital twin couples a physical asset with a virtual model that is kept up to date by the asset's data @grieves2017digital. The literature distinguishes a _digital model_, with no automatic data exchange, a _digital shadow_, where data flows only from the physical object to the model, and a full _digital twin_, where information also flows back @kritzinger2018digital. Our twin is a digital shadow that mirrors the belt, the item being read and the bin counters in real time, commands travel in the opposite direction through the same message bus, but they come from the sequencing logic and not from the twin itself.

== The use case: sorting by color
We chose a conveyor-belt sorter for three reasons. First, it is a closed loop with a clear physical outcome: an object either ends in the right bin or it does not, so success can be measured. Second, it exercises every required component of the project: a TinyML device, additional sensors and an actuator, a gateway and a cloud platform. Third, it is small enough to build, test and demonstrate with the supplied kit.

Objects are placed on the belt and carried to a detection point. When an item is detected, the belt stops, the color sensor is read several times, and the gateway chooses one of three bins (red, green, blue) or a reject bin for uncertain readings. A servo-driven arm then moves to the chosen bin, the belt restarts and the arm diverts the item into the bin.
